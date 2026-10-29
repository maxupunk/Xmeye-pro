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

/// Servidor HTTP local (`127.0.0.1:0`) que realiza o proxy e demuxing em tempo real
/// do comando `OPPlayBack` (`msg_id = 1424/1420/1422`) do NVR para um fluxo
/// H.264/H.265 Annex-B limpo consumido pelo `media_kit`.
///
/// Projetado com controle atômico de geração (`_sessionGeneration`) para que buscas
/// rápidas consecutivas na linha do tempo nunca causem `HttpException: HttpServer is not bound to a socket`
/// nem fechem acidentalmente a sessão substituta mais recente.
class PlaybackProxyServer {
  static const int _maxInitialGopBufferBytes = 4 * 1024 * 1024;

  /// Código interno retornado quando uma requisição `startSegmentProxy` foi substituída
  /// por outra busca mais recente do usuário antes de concluir.
  static const String supersededErrorCode = '__PLAYBACK_SUPERSEDED__';

  HttpServer? _httpServer;
  DvripClient? _ctrlClient;
  DvripClient? _dataClient;
  StreamSubscription<DvripPacket>? _dataSub;
  final List<HttpResponse> _activeResponses = <HttpResponse>[];
  final BytesBuilder _gopBuffer = BytesBuilder(copy: false);

  int _sessionGeneration = 0;
  bool isAudioEnabled = true;
  int _audioFramesReceived = 0;

  int get audioFramesReceived => _audioFramesReceived;
  int get sessionGeneration => _sessionGeneration;

  /// Inicia um servidor local para reproduzir o segmento `segment` do `device`
  /// e retorna a URL HTTP local (`http://127.0.0.1:<port>/playback.ts`).
  Future<Result<String>> startSegmentProxy({
    required DeviceEntity device,
    required RecordingSegment segment,
    DateTime? startFromTime,
    Duration timeout = const Duration(seconds: 6),
    Duration keepAliveInterval = const Duration(seconds: 12),
  }) async {
    final int myGen = ++_sessionGeneration;
    await _closeActiveResources();
    _audioFramesReceived = 0;

    DvripClient? localCtrl;
    DvripClient? localData;
    StreamSubscription<DvripPacket>? localDataSub;
    HttpServer? localServer;

    Future<void> abortLocalOnly() async {
      await localDataSub?.cancel();
      try {
        await localServer?.close(force: true);
      } catch (_) {}
      await localData?.close();
      await localCtrl?.close();
    }

    try {
      final DvripClient ctrl = DvripClient(
        host: device.host,
        port: device.tcpPort,
        timeout: timeout,
        keepAliveInterval: keepAliveInterval,
      );
      localCtrl = ctrl;

      final Result<int> ctrlLogin = await ctrl.loginSessionOnly(
        username: device.username,
        password: device.password,
      );
      if (_sessionGeneration != myGen) {
        await abortLocalOnly();
        return const Failure<String>(supersededErrorCode);
      }
      if (ctrlLogin is Failure<int>) {
        await abortLocalOnly();
        return Failure<String>(ctrlLogin.message, ctrlLogin.cause);
      }

      final DvripClient data = DvripClient(
        host: device.host,
        port: device.tcpPort,
        timeout: timeout,
        keepAliveInterval: keepAliveInterval,
      );
      localData = data;

      final Result<void> dataConn = await data.connect();
      if (_sessionGeneration != myGen) {
        await abortLocalOnly();
        return const Failure<String>(supersededErrorCode);
      }
      if (dataConn is Failure<void>) {
        await abortLocalOnly();
        return Failure<String>(dataConn.message, dataConn.cause);
      }

      // Usa o mesmo SessionID do socket de controle no Claim (1424)
      data.attachSession(ctrl.sessionId);

      final DateTime effectiveStart = startFromTime != null &&
              startFromTime.isAfter(segment.beginTime) &&
              startFromTime.isBefore(segment.endTime)
          ? startFromTime
          : segment.beginTime;

      final String startStr = _formatDvrTime(effectiveStart);
      final String endStr = _formatDvrTime(segment.endTime);

      final Map<String, dynamic> claimBody = <String, dynamic>{
        'Name': 'OPPlayBack',
        'SessionID': ctrl.sessionHex,
        'OPPlayBack': <String, dynamic>{
          'Action': 'Claim',
          'EndTime': endStr,
          'Parameter': <String, dynamic>{
            'FileName': segment.fileName,
            'IntelligentPlayBackEvent': '',
            'IntelligentPlayBackSpeed': 0,
            'PlayMode': 'ByName',
            'TransMode': 'TCP',
            'Value': 0,
          },
          'StartTime': startStr,
        },
      };

      final Result<DvripPacket> claimResp = await data.sendAndWait(
        messageId: 1424,
        expectedResponseIds: const <int>{1425},
        body: claimBody,
      );
      if (_sessionGeneration != myGen) {
        await abortLocalOnly();
        return const Failure<String>(supersededErrorCode);
      }
      if (claimResp is Failure<DvripPacket>) {
        await abortLocalOnly();
        return Failure<String>(claimResp.message, claimResp.cause);
      }

      final XiongmaiDemuxer demuxer = XiongmaiDemuxer();
      final Completer<String> firstFrameCompleter = Completer<String>();
      final Stopwatch playbackStopwatch = Stopwatch()..start();
      MpegTsMuxer? tsMuxer;
      int lastPts = 90000;
      bool hasSeenKeyframe = false;

      localDataSub = data.packetStream.listen(
        (DvripPacket pkt) {
          if (_sessionGeneration != myGen) {
            return;
          }
          if (pkt.messageId == 1422) {
            final List<XiongmaiFrame> frames = demuxer.pushChunk(pkt.payload);
            if (frames.isEmpty) {
              return;
            }

            for (final XiongmaiFrame frame in frames) {
              if (frame.isAudio && frame.data.isNotEmpty) {
                _audioFramesReceived++;
                if (isAudioEnabled) {
                  unawaited(
                    NativeAudioService.instance.playXiongmaiFrame(frame),
                  );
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
              final bool isIFrame =
                  frame.type == XiongmaiFrameType.videoIFrame ||
                      (sc > 0 &&
                          (demuxer.detectedCodec == 'hevc'
                              ? (((nalByte >> 1) & 0x3F) >= 16 &&
                                      ((nalByte >> 1) & 0x3F) <= 21) ||
                                  (((nalByte >> 1) & 0x3F) >= 32 &&
                                      ((nalByte >> 1) & 0x3F) <= 34)
                              : (nalByte & 0x1F) == 7 ||
                                  (nalByte & 0x1F) == 5));

              if (tsMuxer == null) {
                final bool isHevc = demuxer.detectedCodec == 'hevc';
                tsMuxer = MpegTsMuxer(isHevc: isHevc);
              }

              final int elapsedMs = playbackStopwatch.elapsedMilliseconds;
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
              } else if (hasSeenKeyframe &&
                  _activeResponses.isEmpty &&
                  _gopBuffer.length + tsPackets.length <=
                      _maxInitialGopBufferBytes) {
                _gopBuffer.add(tsPackets);
              }

              if (!firstFrameCompleter.isCompleted) {
                firstFrameCompleter.complete(demuxer.detectedCodec);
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
          }
        },
        onDone: () {
          if (_sessionGeneration != myGen) {
            return;
          }
          for (final HttpResponse resp
              in List<HttpResponse>.from(_activeResponses)) {
            try {
              resp.close();
            } catch (_) {}
          }
          _activeResponses.clear();
        },
      );

      final Map<String, dynamic> startBody = <String, dynamic>{
        'Name': 'OPPlayBack',
        'SessionID': ctrl.sessionHex,
        'OPPlayBack': <String, dynamic>{
          'Action': 'Start',
          'EndTime': endStr,
          'Parameter': <String, dynamic>{
            'FileName': segment.fileName,
            'IntelligentPlayBackEvent': '',
            'IntelligentPlayBackSpeed': 0,
            'PlayMode': 'ByName',
            'TransMode': 'TCP',
            'Value': 0,
          },
          'StartTime': startStr,
        },
      };

      await ctrl.sendJson(messageId: 1420, body: startBody);
      if (_sessionGeneration != myGen) {
        await abortLocalOnly();
        return const Failure<String>(supersededErrorCode);
      }

      // Aguarda o primeiro quadro ou prossegue com timeout gracioso
      await firstFrameCompleter.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () => 'h264',
      );
      if (_sessionGeneration != myGen) {
        await abortLocalOnly();
        return const Failure<String>(supersededErrorCode);
      }

      // Faz o bind do HttpServer somente após confirmar que esta geração continua ativa,
      // e captura a porta imediatamente para nunca lançar HttpException.
      final HttpServer server =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      localServer = server;
      final int boundPort = server.port;

      if (_sessionGeneration != myGen) {
        await abortLocalOnly();
        return const Failure<String>(supersededErrorCode);
      }

      _ctrlClient = ctrl;
      _dataClient = data;
      _dataSub = localDataSub;
      _httpServer = server;

      server.listen((HttpRequest request) {
        if (_sessionGeneration != myGen) {
          try {
            request.response.close();
          } catch (_) {}
          return;
        }
        request.response.bufferOutput = false;
        request.response.headers.contentType = ContentType('video', 'mp2t');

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

      return Success<String>('http://127.0.0.1:$boundPort/playback.ts');
    } catch (e) {
      await abortLocalOnly();
      if (_sessionGeneration != myGen) {
        return const Failure<String>(supersededErrorCode);
      }
      await _closeActiveResources();
      return Failure<String>(
        'Não foi possível iniciar o proxy local de reprodução: $e',
        e,
      );
    }
  }

  static String _formatDvrTime(DateTime dt) {
    return '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';
  }

  Future<void> stop() async {
    _sessionGeneration++;
    await _closeActiveResources();
  }

  Future<void> _closeActiveResources() async {
    final StreamSubscription<DvripPacket>? sub = _dataSub;
    _dataSub = null;
    await sub?.cancel();

    _gopBuffer.clear();
    final List<HttpResponse> responses =
        List<HttpResponse>.from(_activeResponses);
    _activeResponses.clear();
    for (final HttpResponse resp in responses) {
      try {
        await resp.close();
      } catch (_) {}
    }

    final HttpServer? server = _httpServer;
    _httpServer = null;
    try {
      await server?.close(force: true);
    } catch (_) {}

    final DvripClient? ctrl = _ctrlClient;
    _ctrlClient = null;
    final DvripClient? data = _dataClient;
    _dataClient = null;

    if (ctrl != null && ctrl.isConnected) {
      try {
        await ctrl.sendJson(
          messageId: 1420,
          body: <String, dynamic>{
            'Name': 'OPPlayBack',
            'SessionID': ctrl.sessionHex,
            'OPPlayBack': <String, dynamic>{
              'Action': 'Stop',
            },
          },
        );
      } catch (_) {}
    }

    await data?.close();
    await ctrl?.close();
  }
}
