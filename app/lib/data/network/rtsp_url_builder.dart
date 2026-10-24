import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/result.dart';
import '../../domain/entities/device_entity.dart';
import '../protocol/dvrip_packet.dart';
import '../protocol/xiongmai_demuxer.dart';
import 'dvrip_client.dart';

/// Construtor de URLs RTSP nativas para visualização ao vivo de baixa latência (porta 554).
abstract final class RtspUrlBuilder {
  /// Constrói a URL RTSP compatível com NVRs/DVRs/IPCs Xiongmai:
  /// `rtsp://<ip>:554/user=<u >&password=<p>&channel=<1..N>&stream=<0|1>.sdp?real_stream`
  static String buildLiveUrl({
    required DeviceEntity device,
    required int channelIndex, // 0-indexed
    required StreamQuality quality,
  }) {
    final int rtspChannel = channelIndex + 1;
    final int streamCode = quality.streamIndex;
    final String encodedUser = Uri.encodeComponent(device.username);
    final String encodedPass = Uri.encodeComponent(device.password);
    return 'rtsp://${device.host}:${device.rtspPort}/'
        'user=$encodedUser&password=$encodedPass'
        '&channel=$rtspChannel&stream=$streamCode.sdp?real_stream';
  }
}

/// Servidor HTTP local (`127.0.0.1:0`) que realiza o proxy e demuxing em tempo real
/// do comando `OPPlayBack` (`msg_id = 1424/1420/1422`) do NVR para um fluxo
/// H.264/H.265 Annex-B limpo consumido pelo `media_kit`.
class PlaybackProxyServer {
  HttpServer? _httpServer;
  DvripClient? _ctrlClient;
  DvripClient? _dataClient;
  StreamSubscription<DvripPacket>? _dataSub;

  /// Inicia um servidor local para reproduzir o segmento `segment` do `device`
  /// e retorna a URL HTTP local (`http://127.0.0.1:<port>/playback.h264`).
  Future<Result<String>> startSegmentProxy({
    required DeviceEntity device,
    required RecordingSegment segment,
  }) async {
    await stop();

    try {
      final HttpServer server =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _httpServer = server;

      server.listen((HttpRequest request) async {
        request.response.bufferOutput = false;
        request.response.headers.contentType =
            ContentType('video', 'h264');

        final DvripClient ctrl = DvripClient(
          host: device.host,
          port: device.tcpPort,
        );
        final DvripClient data = DvripClient(
          host: device.host,
          port: device.tcpPort,
        );
        _ctrlClient = ctrl;
        _dataClient = data;

        final ctrlLogin = await ctrl.loginAndFetchInfo(
          username: device.username,
          password: device.password,
        );
        final dataLogin = await data.loginAndFetchInfo(
          username: device.username,
          password: device.password,
        );

        if (ctrlLogin.isFailure || dataLogin.isFailure) {
          await request.response.close();
          return;
        }

        final String startStr = _formatDvrTime(segment.beginTime);
        final String endStr = _formatDvrTime(segment.endTime);

        final Map<String, dynamic> claimBody = <String, dynamic>{
          'Name': 'OPPlayBack',
          'SessionID': data.sessionHex,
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
        if (claimResp.isFailure) {
          await request.response.close();
          return;
        }

        final XiongmaiDemuxer demuxer = XiongmaiDemuxer();
        _dataSub = data.packetStream.listen(
          (DvripPacket pkt) {
            if (pkt.messageId == 1422) {
              final Uint8List cleanVideo =
                  demuxer.extractAnnexBVideo(pkt.payload);
              if (cleanVideo.isNotEmpty) {
                try {
                  request.response.add(cleanVideo);
                } catch (_) {}
              }
            } else if (pkt.messageId == 1421) {
              // Fim do arquivo de gravação
            }
          },
          onDone: () {
            try {
              request.response.close();
            } catch (_) {}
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

        request.response.done.whenComplete(() async {
          await _cleanupClients();
        });
      });

      final String url = 'http://127.0.0.1:${server.port}/playback.h264';
      return Success<String>(url);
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

  Future<void> _cleanupClients() async {
    await _dataSub?.cancel();
    _dataSub = null;
    await _dataClient?.close();
    _dataClient = null;
    await _ctrlClient?.close();
    _ctrlClient = null;
  }

  Future<void> stop() async {
    await _cleanupClients();
    try {
      await _httpServer?.close(force: true);
    } catch (_) {}
    _httpServer = null;
  }
}

