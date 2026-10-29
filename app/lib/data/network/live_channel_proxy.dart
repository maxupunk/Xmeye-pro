import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/result.dart';
import '../../domain/entities/device_entity.dart';
import '../protocol/dvrip_packet.dart';
import '../protocol/mpeg_ts_muxer.dart';
import '../protocol/xiongmai_demuxer.dart';
import 'dvrip_client.dart';
import 'native_audio_service.dart';

/// Proxy local de vídeo ao vivo via protocolo nativo Xiongmai DVRIP `OPMonitor`
/// (`msg_id = 1413` Claim + `msg_id = 1410` Start -> `msg_id = 1412` Media).
/// Detecta automaticamente se o canal é H.264 (`0x02`) ou H.265/HEVC (`0x03`) no
/// primeiro I-frame e entrega um stream Annex-B limpo em `http://127.0.0.1:<port>/live_ch<N>.ts`.
class LiveChannelProxy {
  static const int _maxInitialGopBufferBytes = 2 * 1024 * 1024;

  HttpServer? _httpServer;
  DvripClient? _ctrlClient;
  DvripClient? _dataClient;
  StreamSubscription<DvripPacket>? _dataSub;
  final List<HttpResponse> _activeResponses = <HttpResponse>[];
  final BytesBuilder _gopBuffer = BytesBuilder(copy: false);
  int _bytesReceived = 0;
  int _audioFramesReceived = 0;
  int _currentChannelIndex = 0;
  String _currentStreamTypeStr = 'Extra1';
  bool isAudioEnabled = false;

  int get bytesReceived => _bytesReceived;
  int get audioFramesReceived => _audioFramesReceived;

  /// Inicia o stream `OPMonitor` na porta TCP 34567 para o canal `channelIndex`
  /// e retorna a URL HTTP local (`http://127.0.0.1:<port>/live_ch<N>.ts`).
  Future<Result<String>> start({
    required DeviceEntity device,
    required int channelIndex,
    required StreamQuality quality,
    Duration timeout = const Duration(seconds: 5),
    Duration keepAliveInterval = const Duration(seconds: 12),
  }) async {
    await stop();
    _currentChannelIndex = channelIndex;
    _currentStreamTypeStr = quality == StreamQuality.hdMain ? 'Main' : 'Extra1';
    _audioFramesReceived = 0;

    try {
      final DvripClient ctrl = DvripClient(
        host: device.host,
        port: device.tcpPort,
        timeout: timeout,
        keepAliveInterval: keepAliveInterval,
      );
      final Result<int> loginRes = await ctrl.loginSessionOnly(
        username: device.username,
        password: device.password,
      );
      if (loginRes is Failure<int>) {
        await ctrl.close();
        return Failure<String>(loginRes.message, loginRes.cause);
      }

      final DvripClient data = DvripClient(
        host: device.host,
        port: device.tcpPort,
        timeout: timeout,
        keepAliveInterval: keepAliveInterval,
      );
      final Result<void> dataConn = await data.connect();
      if (dataConn is Failure<void>) {
        await ctrl.close();
        await data.close();
        return Failure<String>(dataConn.message, dataConn.cause);
      }

      // Importante: o socket de dados usa o MESMO SessionID do socket de controle!
      data.attachSession(ctrl.sessionId);

      _ctrlClient = ctrl;
      _dataClient = data;

      final Map<String, dynamic> monitorParam = <String, dynamic>{
        'Channel': channelIndex,
        'CombinMode': 'NONE',
        'StreamType': _currentStreamTypeStr,
        'TransMode': 'TCP',
      };

      final Result<DvripPacket> claimResp = await data.sendAndWait(
        messageId: 1413,
        expectedResponseIds: const <int>{1414},
        body: <String, dynamic>{
          'Name': 'OPMonitor',
          'SessionID': ctrl.sessionHex,
          'OPMonitor': <String, dynamic>{
            'Action': 'Claim',
            'Parameter': monitorParam,
          },
        },
      );
      if (claimResp is Failure<DvripPacket>) {
        await stop();
        return Failure<String>(claimResp.message, claimResp.cause);
      }

      final XiongmaiDemuxer demuxer = XiongmaiDemuxer();
      final Completer<String> firstVideoFrameCompleter = Completer<String>();
      final Stopwatch streamStopwatch = Stopwatch()..start();
      MpegTsMuxer? tsMuxer;
      int lastPts = 90000;
      bool hasSeenKeyframe = false;

      _dataSub = data.packetStream.listen(
        (DvripPacket pkt) {
          if (pkt.messageId != 1412) {
            return;
          }
          _bytesReceived += pkt.payload.length;
          final List<XiongmaiFrame> frames = demuxer.pushChunk(pkt.payload);
          if (frames.isEmpty) {
            return;
          }

          for (final XiongmaiFrame frame in frames) {
            if (frame.isAudio && frame.data.isNotEmpty) {
              _audioFramesReceived++;
              if (isAudioEnabled) {
                unawaited(NativeAudioService.instance.playXiongmaiFrame(frame));
              }
              continue;
            }
            if (!frame.isVideo || frame.data.isEmpty) {
              continue;
            }

            final Uint8List frameData = frame.data;
            final int sc = frameData.length > 4 && frameData[2] == 0x01
                ? 3
                : (frameData.length > 4 && frameData[3] == 0x01 ? 4 : 0);
            final int nalByte =
                sc > 0 && frameData.length > sc ? frameData[sc] : 0;
            final bool isIFrame = frame.type == XiongmaiFrameType.videoIFrame ||
                (sc > 0 &&
                    (demuxer.detectedCodec == 'hevc'
                        ? (((nalByte >> 1) & 0x3F) >= 16 &&
                                ((nalByte >> 1) & 0x3F) <= 21) ||
                            (((nalByte >> 1) & 0x3F) >= 32 &&
                                ((nalByte >> 1) & 0x3F) <= 34)
                        : (nalByte & 0x1F) == 7 || (nalByte & 0x1F) == 5));

            if (tsMuxer == null) {
              final bool isHevc = demuxer.detectedCodec == 'hevc';
              tsMuxer = MpegTsMuxer(isHevc: isHevc);
            }

            final int elapsedMs = streamStopwatch.elapsedMilliseconds;
            int currentPts = 90000 + (elapsedMs * 90);
            if (currentPts <= lastPts) {
              currentPts = lastPts + 90;
            }
            lastPts = currentPts;

            final BytesBuilder frameTs = BytesBuilder(copy: false);
            if (isIFrame) {
              frameTs.add(tsMuxer!.generatePat());
              frameTs.add(tsMuxer!.generatePmt());
            }
            frameTs.add(tsMuxer!.muxFrame(
              frameData,
              pts: currentPts,
              isIFrame: isIFrame,
            ));
            final Uint8List tsPackets = frameTs.takeBytes();

            if (isIFrame) {
              hasSeenKeyframe = true;
              _gopBuffer.clear();
              _gopBuffer.add(tsPackets);
              if (!firstVideoFrameCompleter.isCompleted) {
                firstVideoFrameCompleter.complete(demuxer.detectedCodec);
              }
            } else if (hasSeenKeyframe &&
                _activeResponses.isEmpty &&
                _gopBuffer.length + tsPackets.length <= _maxInitialGopBufferBytes) {
              // Preserva os P-frames subsequentes do GOP atual enquanto o player conecta no HTTP
              _gopBuffer.add(tsPackets);
            }

            if (_activeResponses.isNotEmpty) {
              for (final HttpResponse resp
                  in List<HttpResponse>.from(_activeResponses)) {
                try {
                  resp.add(tsPackets);
                } catch (_) {
                  _activeResponses.remove(resp);
                }
              }
            }
          }
        },
        onError: (_) {},
        onDone: () {
          for (final HttpResponse resp
              in List<HttpResponse>.from(_activeResponses)) {
            try {
              resp.close();
            } catch (_) {}
          }
          _activeResponses.clear();
        },
      );

      // Dispara o comando Start (1410) no socket de controle
      await ctrl.sendJson(
        messageId: 1410,
        body: <String, dynamic>{
          'Name': 'OPMonitor',
          'SessionID': ctrl.sessionHex,
          'OPMonitor': <String, dynamic>{
            'Action': 'Start',
            'Parameter': monitorParam,
          },
        },
      );

      // Aguarda o primeiro I-frame para identificar o codec exato (GOP de HD pode levar até 4s)
      await firstVideoFrameCompleter.future.timeout(
        const Duration(milliseconds: 5000),
      );

      final HttpServer server =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _httpServer = server;

      server.listen((HttpRequest request) {
        request.response.bufferOutput = false;
        request.response.headers.contentType =
            ContentType('video', 'mp2t');

        if (tsMuxer != null) {
          try {
            request.response.add(tsMuxer!.generatePat());
            request.response.add(tsMuxer!.generatePmt());
          } catch (_) {}
        }

        if (_gopBuffer.isNotEmpty) {
          try {
            request.response.add(_gopBuffer.toBytes());
          } catch (_) {}
        }
        _activeResponses.add(request.response);
        request.response.done.whenComplete(() {
          _activeResponses.remove(request.response);
        });
      });

      return Success<String>(
        'http://127.0.0.1:${server.port}/live_ch${channelIndex + 1}.ts',
      );
    } on TimeoutException {
      await stop();
      return Failure<String>(
        'Canal ${channelIndex + 1} sem sinal de vídeo na câmera.',
      );
    } catch (e) {
      await stop();
      return Failure<String>('Erro ao abrir canal ${channelIndex + 1}: $e', e);
    }
  }

  Future<void> stop() async {
    await _dataSub?.cancel();
    _dataSub = null;
    _gopBuffer.clear();
    for (final HttpResponse resp in List<HttpResponse>.from(_activeResponses)) {
      try {
        await resp.close();
      } catch (_) {}
    }
    _activeResponses.clear();
    try {
      await _httpServer?.close(force: true);
    } catch (_) {}
    _httpServer = null;

    // Envia Stop defensivo para o NVR liberar o canal antes de encerrar o socket TCP
    if (_ctrlClient != null && _ctrlClient!.isConnected) {
      try {
        await _ctrlClient!.sendJson(
          messageId: 1410,
          body: <String, dynamic>{
            'Name': 'OPMonitor',
            'SessionID': _ctrlClient!.sessionHex,
            'OPMonitor': <String, dynamic>{
              'Action': 'Stop',
              'Parameter': <String, dynamic>{
                'Channel': _currentChannelIndex,
                'StreamType': _currentStreamTypeStr,
              },
            },
          },
        );
      } catch (_) {}
    }

    await _dataClient?.close();
    _dataClient = null;
    await _ctrlClient?.close();
    _ctrlClient = null;
  }
}

