import '../../core/utils/result.dart';
import '../../core/utils/sofia_md5.dart';
import '../../domain/entities/remote_camera_entity.dart';
import 'dvrip_client.dart';

/// Consulta, através da sessão do NVR, os dados da câmera IP vinculada a cada
/// canal digital (endereço, porta, protocolo, fluxo e firmware da câmera).
///
/// Firmwares diferentes expõem a configuração com nomes distintos, por isso as
/// chaves são tentadas em ordem de preferência.
class DvripRemoteChannelService {
  static const int _configGetMsgId = 1042;
  static const List<String> _remoteDeviceKeys = <String>[
    'NetWork.RemoteDeviceV3',
    'NetWork.RemoteDevice',
  ];

  final DvripClient _client;

  const DvripRemoteChannelService(this._client);

  /// Retorna a câmera configurada em cada canal digital (índice → câmera).
  /// Canais analógicos ou vazios simplesmente não aparecem no mapa.
  Future<Result<Map<int, RemoteCameraInfo>>> fetchAllRemoteCameras() async {
    String lastError = 'O gravador não informou as câmeras IP dos canais.';
    for (final String key in _remoteDeviceKeys) {
      final Result<Map<String, dynamic>> res = await _client.requestJson(
        messageId: _configGetMsgId,
        name: key,
      );
      if (res is Failure<Map<String, dynamic>>) {
        lastError = res.message;
        continue;
      }
      final Map<int, RemoteCameraInfo> cameras = parseCameras(
        res.dataOrNull![key],
        isLegacyFormat: key != _remoteDeviceKeys.first,
      );
      return Success<Map<int, RemoteCameraInfo>>(cameras);
    }
    return Failure<Map<int, RemoteCameraInfo>>(lastError);
  }

  /// Retorna a câmera configurada no [channel], ou `null` quando o canal não
  /// possui câmera IP (canal analógico/vazio).
  Future<Result<RemoteCameraInfo?>> fetchRemoteCamera(int channel) async {
    final Result<Map<int, RemoteCameraInfo>> all =
        await fetchAllRemoteCameras();
    return all.map((Map<int, RemoteCameraInfo> map) => map[channel]);
  }

  /// Consulta modelo, firmware e serial da câmera do [channel] (`CameraVersionInfo`).
  Future<Result<RemoteCameraVersion>> fetchCameraVersion(int channel) async {
    final String key = 'CameraVersionInfo.[$channel]';
    final Result<Map<String, dynamic>> res = await _client.requestJson(
      messageId: _configGetMsgId,
      name: key,
    );
    return res.map((Map<String, dynamic> json) {
      final Map<String, dynamic>? data = _firstMap(json[key]);
      return data == null
          ? const RemoteCameraVersion()
          : RemoteCameraVersion.fromJson(data);
    });
  }

  /// Converte a resposta de `NetWork.RemoteDeviceV3` (ou, com
  /// [isLegacyFormat], de `NetWork.RemoteDevice`) em câmeras por canal.
  ///
  /// Observado em campo (NVR/HVR Xiongmai):
  /// - no V3, o `Enable` do *decodificador* pode vir `false` mesmo com o canal
  ///   transmitindo, por isso a situação considera apenas o `Enable` do canal;
  /// - o formato legado devolve valores de fábrica (ex.: `192.168.0.10`) em
  ///   canais sem uso, por isso nele somente entradas habilitadas são aceitas.
  static Map<int, RemoteCameraInfo> parseCameras(
    Object? data, {
    bool isLegacyFormat = false,
  }) {
    final List<Object?> entries = data is List ? data : <Object?>[data];
    final Map<int, RemoteCameraInfo> cameras = <int, RemoteCameraInfo>{};
    for (int i = 0; i < entries.length; i++) {
      final RemoteCameraInfo? cam = _parseChannelEntry(i, entries[i]);
      if (cam != null && (!isLegacyFormat || cam.isEnabled)) {
        cameras[i] = cam;
      }
    }
    return cameras;
  }

  static RemoteCameraInfo? _parseChannelEntry(int channel, Object? entry) {
    final Map<String, dynamic>? channelCfg = _firstMap(entry);
    if (channelCfg == null) {
      return null;
    }
    final Object? decoders = channelCfg['Decoder'];
    final List<Map<String, dynamic>> decoderList = decoders is List
        ? decoders
              .whereType<Map<dynamic, dynamic>>()
              .map((Map<dynamic, dynamic> m) => m.cast<String, dynamic>())
              .toList()
        : <Map<String, dynamic>>[channelCfg];
    if (decoderList.isEmpty) {
      return null;
    }
    // Prefere o decodificador habilitado (configurações com várias câmeras em rodízio).
    final Map<String, dynamic> dec = decoderList.firstWhere(
      (Map<String, dynamic> d) => d['Enable'] == true,
      orElse: () => decoderList.first,
    );

    String str(String key) =>
        dec[key] is String ? (dec[key] as String).trim() : '';
    final int port = dec['Port'] is int ? dec['Port'] as int : 0;

    final RemoteCameraInfo info = RemoteCameraInfo(
      channel: channel,
      isEnabled: channelCfg['Enable'] != false,
      ipAddress: _parseIp(dec['IPAddress']),
      port: port,
      protocol: str('Protocol'),
      deviceType: str('DevType'),
      username: str('UserName'),
      streamType: str('StreamType'),
      serialNumber: str('SerialNo'),
      macAddress: str('MacAddr'),
      mainRtspUrl: str('MainRtspUrl'),
      subRtspUrl: str('SubRtspUrl'),
    );
    return info.hasCamera ? info : null;
  }

  /// Aceita IP pontilhado (`"10.0.0.20"`) ou hexadecimal little-endian (`"0x1400000a"`).
  static String _parseIp(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) {
      return '';
    }
    final String value = raw.trim();
    if (value.contains('.')) {
      return value;
    }
    return DvripCryptoUtils.parseLittleEndianHexIp(value);
  }

  static Map<String, dynamic>? _firstMap(Object? raw) {
    if (raw is Map) {
      return raw.cast<String, dynamic>();
    }
    if (raw is List && raw.isNotEmpty && raw.first is Map) {
      return (raw.first as Map<dynamic, dynamic>).cast<String, dynamic>();
    }
    return null;
  }
}
