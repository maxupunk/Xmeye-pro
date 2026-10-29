import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../core/utils/result.dart';
import '../../core/utils/sofia_md5.dart';
import '../../domain/entities/device_entity.dart';
import '../protocol/dvrip_packet.dart';
import '../protocol/g711_codec.dart';
import '../protocol/xiongmai_demuxer.dart';
import 'dvrip_client.dart';
import 'native_audio_service.dart';

/// Destino do áudio bidirecional (`OPTalk` / Intercom) conforme `MonitorTalkFragment` e `libFunSDK.so`.
enum TalkTargetMode {
  /// Fala diretamente no alto-falante da câmera IPC selecionada (`AcrossStart` / `AcrossStop`, `Channel = ch`).
  ipcChannel,

  /// Fala na saída de áudio local do gravador NVR/DVR (`Start` / `Stop`, `st_0_nSupIpcTalk = 0`).
  nvrDevice,

  /// Transmite simultaneamente para todas as câmeras IPC do NVR (`AcrossStart` / `AcrossStop`, `Channel = -1`).
  broadcast,
}

/// Serviço de Áudio Bidirecional (`OPTalk` — `msg_id = 1434 / 1430 / 1432 / 1433`) para câmeras e NVRs Xiongmai.
///
/// Fluxo completo do protocolo DVRIP (extraído de `libFunSDK.so` `NewMediaControlPTL`, `NewAudioFrameHead`,
/// `NewMediaDataPTL`, `OPTalkBean.java` e `C15259t.java`):
/// 1. Abre socket de controle (`1000 -> 1001`) e socket de dados com mesmo `SessionID`.
/// 2. Para fala em câmera IPC (`ipcChannel` ou `broadcast`), valida `SupportIPCTalk` (`msg_id = 1362`)
///    e usa `Action: "Claim"` (`1434 -> 1435`) no socket de dados e `Action: "AcrossStart"` (`1430 -> 1431`)
///    no socket de controle, com `AudioFormat` e `Channel` diretamente dentro do objeto `OPTalk`.
/// 3. Ao iniciar a transmissão do microfone, envia `Action: "PauseUpload"` (`1430`) para silenciar o upload
///    de áudio reverso da câmera enquanto o usuário fala; ao pausar/soltar, envia `Action: "ResumeUpload"`.
/// 4. Captura microfone em `8000 Hz`, 16-bit PCM mono, fatia em blocos de `640` bytes (`40ms`),
///    codifica em `320` bytes G.711A com cabeçalho de 8 bytes `00 00 01 FA 0E 02 40 01` e envia em
///    `msg_id = 1432` com `version = 1`, `sequence = 0` e `header[12] = RealChannelNo & 0xFF`.
class TalkIntercomService {
  static const int _pcmChunkBytes = 640; // 320 amostras * 2 bytes = 40ms @ 8kHz

  /// Formato de áudio padrão exigido por `MNetSDK::CProtocolNetIP::NewMediaControlPTL` (`libFunSDK.so`).
  static const Map<String, dynamic> funSdkAudioFormat = <String, dynamic>{
    'BitRate': 0,
    'EncodeType': 'G711_ALAW',
    'SampleBit': 8,
    'SampleRate': 8,
  };

  DvripClient? _ctrlClient;
  DvripClient? _dataClient;
  StreamSubscription<DvripPacket>? _dataSub;
  StreamSubscription<DvripPacket>? _ctrlSub;
  StreamSubscription<Uint8List>? _micSub;

  final BytesBuilder _pcmAccumulator = BytesBuilder(copy: false);
  final ValueNotifier<double> micLevelNotifier = ValueNotifier<double>(0.0);

  bool _isSessionActive = false;
  bool _isTransmitting = false;
  int _activeChannel = 0;
  TalkTargetMode _targetMode = TalkTargetMode.ipcChannel;
  int _packetsSent = 0;

  bool get isSessionActive => _isSessionActive;
  bool get isTransmitting => _isTransmitting;
  int get activeChannel => _activeChannel;
  TalkTargetMode get targetMode => _targetMode;
  int get packetsSent => _packetsSent;

  /// Constrói o corpo JSON de controle `OPTalk` (`Claim`, `AcrossStart`/`Start`, `AcrossStop`/`Stop`)
  /// seguindo exatamente `MNetSDK::CProtocolNetIP::NewMediaControlPTL` de `libFunSDK.so`.
  static Map<String, dynamic> buildTalkControlBody({
    required String sessionHex,
    required String action,
    required int channelIndex,
    required TalkTargetMode mode,
  }) {
    final Map<String, dynamic> opTalk = <String, dynamic>{
      'Action': action,
      'AudioFormat': funSdkAudioFormat,
    };
    if (mode != TalkTargetMode.nvrDevice) {
      opTalk['Channel'] =
          mode == TalkTargetMode.broadcast ? -1 : channelIndex;
    }
    return <String, dynamic>{
      'Name': 'OPTalk',
      'SessionID': sessionHex,
      'OPTalk': opTalk,
    };
  }

  /// Constrói o corpo JSON de `PauseUpload` / `ResumeUpload` conforme `C15259t.java` e `OPTalkBean.java`.
  /// Quando `transmitting == true` (usuário falando no microfone), envia `PauseUpload` para pausar
  /// o retorno de áudio da câmera; quando `transmitting == false`, envia `ResumeUpload`.
  static Map<String, dynamic> buildUploadStateBody({
    required String sessionHex,
    required bool transmitting,
  }) {
    return <String, dynamic>{
      'Name': 'OPTalk',
      'SessionID': sessionHex,
      'OPTalk': <String, dynamic>{
        'Action': transmitting ? 'PauseUpload' : 'ResumeUpload',
        'Parameter': const <String, dynamic>{
          'Cause': 'No',
        },
      },
    };
  }

  /// Calcula o byte de canal real (`header[12]` / `totalPackets`) do pacote `msg_id = 1432`
  /// conforme `CNetDevice::GetRealChannelNo` (`0x50f520`) e `InitMsg` (`0x52eb74`) em `libFunSDK.so`.
  static int headerChannelByteForMode({
    required int channelIndex,
    required TalkTargetMode mode,
  }) {
    return switch (mode) {
      TalkTargetMode.ipcChannel => channelIndex & 0xFF,
      TalkTargetMode.broadcast => 0xFF, // -1 & 0xFF
      TalkTargetMode.nvrDevice => 0,
    };
  }

  /// Inicia a sessão `OPTalk` e começa a capturar e transmitir o microfone em tempo real.
  Future<Result<void>> startTalk({
    required DeviceEntity device,
    required int channelIndex,
    TalkTargetMode mode = TalkTargetMode.ipcChannel,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    await stopTalk();

    _activeChannel = channelIndex;
    _targetMode = mode;
    _packetsSent = 0;
    _pcmAccumulator.clear();

    try {
      // 1. Verifica e inicia a captura do microfone nativo (8kHz 16-bit mono)
      final bool micStarted = await NativeAudioService.instance.startMicCapture();
      if (!micStarted) {
        return const Failure<void>(
          'Não foi possível acessar o microfone. Verifique a permissão de áudio do aplicativo.',
        );
      }

      // 2. Autentica sessão DVRIP de controle
      final DvripClient ctrl = DvripClient(
        host: device.host,
        port: device.tcpPort,
        timeout: timeout,
      );
      final Result<int> loginRes = await ctrl.loginSessionOnly(
        username: device.username,
        password: device.password,
      );
      if (loginRes is Failure<int>) {
        await NativeAudioService.instance.stopMicCapture();
        await ctrl.close();
        return Failure<void>(loginRes.message, loginRes.cause);
      }

      // 2.1. Se o destino for uma câmera IPC específica, verifica se o canal possui câmera com alto-falante
      // ativo (`ChannelSystemFunction.SupportIPCTalk`) para orientar o usuário caso o canal esteja vazio.
      if (mode == TalkTargetMode.ipcChannel) {
        final Result<Map<int, bool>> talkCapRes =
            await ctrl.fetchChannelIpcTalkSupport();
        if (talkCapRes is Success<Map<int, bool>>) {
          final Map<int, bool> capMap = talkCapRes.value;
          if (capMap.containsKey(channelIndex) &&
              capMap[channelIndex] == false) {
            await NativeAudioService.instance.stopMicCapture();
            await ctrl.close();
            return Failure<void>(
              'O canal CH-${(channelIndex + 1).toString().padLeft(2, '0')} não possui câmera IPC com suporte a áudio bidirecional conectada.',
            );
          }
        }
      }

      // 3. Conecta socket de dados com o mesmo SessionID
      final DvripClient data = DvripClient(
        host: device.host,
        port: device.tcpPort,
        timeout: timeout,
      );
      final Result<void> dataConn = await data.connect();
      if (dataConn is Failure<void>) {
        await NativeAudioService.instance.stopMicCapture();
        await ctrl.close();
        await data.close();
        return Failure<void>(dataConn.message, dataConn.cause);
      }
      data.attachSession(ctrl.sessionId);

      _ctrlClient = ctrl;
      _dataClient = data;

      // 4. Escuta pacotes 1432 e 1433 (TALK_DATA / TALK_RSP_DATA) vindos do NVR/Câmera quando não estamos transmitindo
      final XiongmaiDemuxer talkDemuxer = XiongmaiDemuxer();
      void handleIncomingPacket(DvripPacket pkt) {
        if ((pkt.messageId != 1432 && pkt.messageId != 1433) ||
            _isTransmitting) {
          return;
        }
        final List<XiongmaiFrame> frames = talkDemuxer.pushChunk(pkt.payload);
        for (final XiongmaiFrame frame in frames) {
          if (frame.isAudio && frame.data.isNotEmpty) {
            unawaited(NativeAudioService.instance.playXiongmaiFrame(frame));
          }
        }
      }

      _dataSub = data.packetStream.listen(handleIncomingPacket, onError: (_) {});
      _ctrlSub = ctrl.packetStream.listen(handleIncomingPacket, onError: (_) {});

      // 5. Envia OPTalk Claim (1434 -> 1435) no socket de dados
      final Result<DvripPacket> claimResp = await data.sendAndWait(
        messageId: 1434,
        expectedResponseIds: const <int>{1435},
        body: buildTalkControlBody(
          sessionHex: ctrl.sessionHex,
          action: 'Claim',
          channelIndex: channelIndex,
          mode: mode,
        ),
      );

      if (claimResp is Failure<DvripPacket> && !data.isConnected) {
        await stopTalk();
        return Failure<void>(claimResp.message, claimResp.cause);
      }

      // 6. Envia OPTalk AcrossStart (para câmera IPC / Broadcast) ou Start (para NVR local) no socket de controle (1430 -> 1431)
      final String startAction =
          mode == TalkTargetMode.nvrDevice ? 'Start' : 'AcrossStart';
      final Result<DvripPacket> startResp = await ctrl.sendAndWait(
        messageId: 1430,
        expectedResponseIds: const <int>{1431},
        body: buildTalkControlBody(
          sessionHex: ctrl.sessionHex,
          action: startAction,
          channelIndex: channelIndex,
          mode: mode,
        ),
      );

      if (startResp is Success<DvripPacket>) {
        final Map<String, dynamic>? respJson =
            DvripCryptoUtils.tryParseJsonMap(startResp.value.payload);
        final Object? ret = respJson?['Ret'];
        if (ret != null &&
            !DvripClient.isAcceptableCommandRet(ret) &&
            ret != 603) {
          await stopTalk();
          return Failure<void>(
            'O gravador recusou iniciar o intercomunicador neste canal (Ret=$ret).',
          );
        }
      } else if (startResp is Failure<DvripPacket>) {
        await stopTalk();
        return Failure<void>(startResp.message, startResp.cause);
      }

      // 7. Envia PauseUpload ao iniciar a fala (conforme C15259t.m38309v do XMEye Pro)
      try {
        await ctrl.sendJson(
          messageId: 1430,
          body: buildUploadStateBody(
            sessionHex: ctrl.sessionHex,
            transmitting: true,
          ),
        );
      } catch (_) {}

      _isSessionActive = true;
      _isTransmitting = true;
      NativeAudioService.instance.setTalkbackSuppression(true);

      // 8. Assina os blocos PCM16 do microfone, codifica em G.711A e envia via msg_id = 1432
      _micSub = NativeAudioService.instance.micChunkStream.listen(
        _onMicPcmChunk,
        onError: (_) {},
      );

      return const Success<void>(null);
    } catch (e) {
      await stopTalk();
      return Failure<void>('Falha ao iniciar intercomunicador: $e', e);
    }
  }

  /// Pausa ou retoma o envio dos pacotes de voz dentro de uma sessão `OPTalk` ativa.
  Future<void> setTransmitting(bool transmitting) async {
    if (!_isSessionActive || _isTransmitting == transmitting) {
      return;
    }
    _isTransmitting = transmitting;
    NativeAudioService.instance.setTalkbackSuppression(transmitting);
    if (!transmitting) {
      micLevelNotifier.value = 0.0;
      _pcmAccumulator.clear();
    }

    final DvripClient? ctrl = _ctrlClient;
    if (ctrl != null && ctrl.isConnected) {
      try {
        await ctrl.sendJson(
          messageId: 1430,
          body: buildUploadStateBody(
            sessionHex: ctrl.sessionHex,
            transmitting: transmitting,
          ),
        );
      } catch (_) {}
    }
  }

  void _onMicPcmChunk(Uint8List chunk) {
    if (!_isSessionActive || !_isTransmitting || chunk.isEmpty) {
      return;
    }

    micLevelNotifier.value = G711Codec.computePcm16NormalizedLevel(chunk);
    _pcmAccumulator.add(chunk);

    if (_pcmAccumulator.length < _pcmChunkBytes) {
      return;
    }

    final Uint8List allBytes = _pcmAccumulator.takeBytes();
    final int headerChannelByte = headerChannelByteForMode(
      channelIndex: _activeChannel,
      mode: _targetMode,
    );

    int offset = 0;
    while (offset + _pcmChunkBytes <= allBytes.length) {
      final Uint8List pcmBlock = Uint8List.sublistView(
        allBytes,
        offset,
        offset + _pcmChunkBytes,
      );
      offset += _pcmChunkBytes;

      final Uint8List xmAudioFrame =
          G711Codec.encodePcm16ToXiongmaiG711aFrame(pcmBlock);

      final DvripClient? data = _dataClient;
      final DvripClient? ctrl = _ctrlClient;
      if (data != null && data.isConnected) {
        unawaited(
          data
              .sendBinary(
                messageId: 1432,
                payload: xmAudioFrame,
                version: 1,
                sequenceOverride: 0,
                totalPackets: headerChannelByte,
              )
              .catchError((_) {}),
        );
        _packetsSent++;
      } else if (ctrl != null && ctrl.isConnected) {
        unawaited(
          ctrl
              .sendBinary(
                messageId: 1432,
                payload: xmAudioFrame,
                version: 1,
                sequenceOverride: 0,
                totalPackets: headerChannelByte,
              )
              .catchError((_) {}),
        );
        _packetsSent++;
      }
    }

    if (offset < allBytes.length) {
      _pcmAccumulator.add(Uint8List.sublistView(allBytes, offset));
    }
  }

  /// Encerra a transmissão de voz, libera o microfone e fecha os sockets `OPTalk`.
  Future<void> stopTalk() async {
    _isTransmitting = false;
    _isSessionActive = false;
    NativeAudioService.instance.setTalkbackSuppression(false);
    micLevelNotifier.value = 0.0;
    _pcmAccumulator.clear();

    await _micSub?.cancel();
    _micSub = null;
    await NativeAudioService.instance.stopMicCapture();

    await _dataSub?.cancel();
    _dataSub = null;
    await _ctrlSub?.cancel();
    _ctrlSub = null;

    if (_ctrlClient != null && _ctrlClient!.isConnected) {
      final String stopAction =
          _targetMode == TalkTargetMode.nvrDevice ? 'Stop' : 'AcrossStop';
      try {
        await _ctrlClient!.sendJson(
          messageId: 1430,
          body: buildUploadStateBody(
            sessionHex: _ctrlClient!.sessionHex,
            transmitting: false,
          ),
        );
        await _ctrlClient!.sendJson(
          messageId: 1430,
          body: buildTalkControlBody(
            sessionHex: _ctrlClient!.sessionHex,
            action: stopAction,
            channelIndex: _activeChannel,
            mode: _targetMode,
          ),
        );
      } catch (_) {}
    }

    await _dataClient?.close();
    _dataClient = null;
    await _ctrlClient?.close();
    _ctrlClient = null;
  }
}
