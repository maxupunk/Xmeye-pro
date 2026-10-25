import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/result.dart';
import '../../domain/entities/device_entity.dart';
import '../protocol/dvrip_packet.dart';
import '../protocol/mpeg_ts_muxer.dart';
import '../protocol/xiongmai_demuxer.dart';
import 'dvrip_client.dart';

/// Servidor HTTP local (`127.0.0.1:0`) que realiza o proxy e demuxing em tempo real
/// do comando `OPPlayBack` (`msg_id = 1424/1420/1422`) do NVR para um fluxo
/// H.264/H.265 Annex-B limpo consumido pelo `media_kit`.
class PlaybackProxyServer {
  HttpServer? _httpServer;
  DvripClient? _ctrlClient;
  DvripClient? _dataClient;
  StreamSubscription<DvripPacket>? _dataSub;
  final List<HttpResponse> _activeResponses = <HttpResponse>[];
  Uint8List _initialBuffer = Uint8List(0);

  /// Inicia um servidor local para reproduzir o segmento `segment` do `device`
  /// e retorna a URL HTTP local (`http://127.0.0.1:<port>/playback.ts`).
  Future<Result<String>> startSegmentProxy({
    required DeviceEntity device,
    required RecordingSegment segment,
    DateTime? startFromTime,
  }) async {
    await stop();

    try {
      final DvripClient ctrl = DvripClient(
        host: device.host,
        port: device.tcpPort,
      );
      final Result<int> ctrlLogin = await ctrl.loginSessionOnly(
        username: device.username,
        password: device.password,
      );
      if (ctrlLogin is Failure<int>) {
        await ctrl.close();
        return Failure<String>(ctrlLogin.message, ctrlLogin.cause);
      }

      final DvripClient data = DvripClient(
        host: device.host,
        port: device.tcpPort,
      );
      final Result<void> dataConn = await data.connect();
      if (dataConn is Failure<void>) {
        await ctrl.close();
        await data.close();
        return Failure<String>(dataConn.message, dataConn.cause);
      }

      // Usa o mesmo SessionID do socket de controle no Claim (1424)
      data.attachSession(ctrl.sessionId);

      _ctrlClient = ctrl;
      _dataClient = data;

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
      if (claimResp is Failure<DvripPacket>) {
        await stop();
        return Failure<String>(claimResp.message, claimResp.cause);
      }

      final XiongmaiDemuxer demuxer = XiongmaiDemuxer();
      final Completer<String> firstFrameCompleter = Completer<String>();
      final Stopwatch playbackStopwatch = Stopwatch()..start();
      MpegTsMuxer? tsMuxer;
      int lastPts = 90000;
      Uint8List? latestKeyframeTs;

      _dataSub = data.packetStream.listen(
        (DvripPacket pkt) {
          if (pkt.messageId == 1422) {
            final List<XiongmaiFrame> frames = demuxer.pushChunk(pkt.payload);
            if (frames.isEmpty) {
              return;
            }

            for (final XiongmaiFrame frame in frames) {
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
                latestKeyframeTs = tsPackets;
              }
              if (!firstFrameCompleter.isCompleted) {
                firstFrameCompleter.complete(demuxer.detectedCodec);
              }

              if (_activeResponses.isEmpty) {
                if (latestKeyframeTs != null) {
                  _initialBuffer = latestKeyframeTs!;
                }
              } else {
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
          for (final HttpResponse resp
              in List<HttpResponse>.from(_activeResponses)) {
            try {
              resp.close();
            } catch (_) {}
          }
          _activeResponses.clear();
        },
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

        if (_initialBuffer.isNotEmpty) {
          try {
            request.response.add(_initialBuffer);
          } catch (_) {}
        }
        _activeResponses.add(request.response);
        request.response.done.whenComplete(() {
          _activeResponses.remove(request.response);
        });
      });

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

      // Aguarda o primeiro quadro ou prossegue com timeout gracioso
      await firstFrameCompleter.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => 'h264',
      );

      return Success<String>('http://127.0.0.1:${server.port}/playback.ts');
    } catch (e) {
      await stop();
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
    await _dataSub?.cancel();
    _dataSub = null;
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

    // Notifica o NVR que o playback foi encerrado antes de fechar o socket TCP
    if (_ctrlClient != null && _ctrlClient!.isConnected) {
      try {
        await _ctrlClient!.sendJson(
          messageId: 1420,
          body: <String, dynamic>{
            'Name': 'OPPlayBack',
            'SessionID': _ctrlClient!.sessionHex,
            'OPPlayBack': <String, dynamic>{
              'Action': 'Stop',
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

