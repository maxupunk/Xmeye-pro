/// Câmera IP vinculada a um canal digital do NVR
/// (`NetWork.RemoteDeviceV3` / `NetWork.RemoteDevice`, campo `Decoder`).
class RemoteCameraInfo {
  final int channel;
  final bool isEnabled;
  final String ipAddress;
  final int port;
  final String protocol;
  final String deviceType;
  final String username;
  final String streamType;
  final String serialNumber;
  final String macAddress;
  final String mainRtspUrl;
  final String subRtspUrl;

  const RemoteCameraInfo({
    required this.channel,
    this.isEnabled = false,
    this.ipAddress = '',
    this.port = 0,
    this.protocol = '',
    this.deviceType = '',
    this.username = '',
    this.streamType = '',
    this.serialNumber = '',
    this.macAddress = '',
    this.mainRtspUrl = '',
    this.subRtspUrl = '',
  });

  /// `true` quando há um endereço de câmera configurado no canal.
  bool get hasCamera => ipAddress.isNotEmpty && ipAddress != '0.0.0.0';

  /// Endereço no formato `ip:porta` para exibição.
  String get endpoint => port > 0 ? '$ipAddress:$port' : ipAddress;

  /// Rótulo amigável do fluxo usado pelo NVR para receber a câmera.
  String get streamLabel => switch (streamType.toUpperCase()) {
    'MAIN' || 'MAINSTREAM' => 'Principal (HD)',
    'SUB' || 'EXTRA' || 'SUBSTREAM' => 'Secundário (SD)',
    '' => '—',
    _ => streamType,
  };
}

/// Identificação de firmware/hardware de uma câmera IP (`CameraVersionInfo`).
class RemoteCameraVersion {
  final String hardware;
  final String softwareVersion;
  final String buildTime;
  final String serialNumber;

  const RemoteCameraVersion({
    this.hardware = '',
    this.softwareVersion = '',
    this.buildTime = '',
    this.serialNumber = '',
  });

  bool get isEmpty =>
      hardware.isEmpty && softwareVersion.isEmpty && serialNumber.isEmpty;

  factory RemoteCameraVersion.fromJson(Map<String, dynamic> json) {
    String str(String key) =>
        json[key] is String ? (json[key] as String).trim() : '';
    return RemoteCameraVersion(
      hardware: str('HardWare'),
      softwareVersion: str('SoftWareVersion'),
      buildTime: str('BuildTime'),
      serialNumber: str('SerialNo'),
    );
  }
}
