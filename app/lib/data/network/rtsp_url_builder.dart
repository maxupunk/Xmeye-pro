import '../../domain/entities/device_entity.dart';

export 'live_channel_proxy.dart';
export 'playback_proxy_server.dart';

/// Construtor de URLs RTSP nativas para visualização ao vivo (porta padrão 554).
abstract final class RtspUrlBuilder {
  /// Constrói a URL RTSP compatível com NVRs/DVRs/IPCs Xiongmai:
  /// `rtsp://<ip>:554/user=<u>&password=<p>&channel=<1..N>&stream=<0|1>.sdp?real_stream`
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
