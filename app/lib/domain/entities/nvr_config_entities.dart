/// Entidades de domínio para as configurações remotas do NVR / DVR / IPC via protocolo DVRIP.
/// Baseado nas estruturas de dados oficiais do XMeye Pro (`com.lib.bean.JsonConfig`, `com.lib.sdk.bean.*`).
library;

/// Informações do sistema do NVR (`SystemInfo`).
class NvrSystemInfo {
  final String serialNumber;
  final String hardware;
  final String softwareVersion;
  final String buildTime;
  final int videoInChannels;
  final int digitalChannels;
  final int talkInChannels;
  final String deviceType;

  const NvrSystemInfo({
    this.serialNumber = '',
    this.hardware = '',
    this.softwareVersion = '',
    this.buildTime = '',
    this.videoInChannels = 0,
    this.digitalChannels = 0,
    this.talkInChannels = 0,
    this.deviceType = 'NVR',
  });

  int get totalChannels =>
      (videoInChannels + digitalChannels) > 0 ? (videoInChannels + digitalChannels) : 8;

  factory NvrSystemInfo.fromJson(Map<String, dynamic> json) {
    return NvrSystemInfo(
      serialNumber: json['SerialNo']?.toString() ?? json['SN']?.toString() ?? '',
      hardware: json['HardWare']?.toString() ?? '',
      softwareVersion: json['SoftWareVersion']?.toString() ?? '',
      buildTime: json['BuildTime']?.toString() ?? '',
      videoInChannels: _parseInt(json['VideoInChannel']),
      digitalChannels: _parseInt(json['DigChannel']),
      talkInChannels: _parseInt(json['TalkInChannel']),
      deviceType: json['DeviceType']?.toString() ?? 'NVR',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'SerialNo': serialNumber,
        'HardWare': hardware,
        'SoftWareVersion': softwareVersion,
        'BuildTime': buildTime,
        'VideoInChannel': videoInChannels,
        'DigChannel': digitalChannels,
        'TalkInChannel': talkInChannels,
        'DeviceType': deviceType,
      };

  static int _parseInt(Object? val) {
    if (val is int) return val;
    if (val is String) return int.tryParse(val) ?? 0;
    return 0;
  }
}

/// Formato de compressão e parâmetros de um stream de vídeo (Main ou Sub).
class NvrStreamFormatConfig {
  final String resolution;
  final int fps;
  final int quality; // 1 (Pior) a 6 (Melhor)
  final String compression; // H.264, H.265
  final int bitRate;
  final String bitRateControl; // VBR, CBR
  final bool videoEnable;
  final bool audioEnable;

  const NvrStreamFormatConfig({
    required this.resolution,
    required this.fps,
    this.quality = 3,
    this.compression = 'H.264',
    this.bitRate = 2048,
    this.bitRateControl = 'VBR',
    this.videoEnable = true,
    this.audioEnable = true,
  });

  String get qualityLabel => switch (quality) {
        1 => '1 - Muito Baixa',
        2 => '2 - Baixa',
        3 => '3 - Normal',
        4 => '4 - Boa',
        5 => '5 - Muito Boa',
        6 => '6 - Excelente',
        _ => '$quality',
      };

  NvrStreamFormatConfig copyWith({
    String? resolution,
    int? fps,
    int? quality,
    String? compression,
    int? bitRate,
    String? bitRateControl,
    bool? videoEnable,
    bool? audioEnable,
  }) {
    return NvrStreamFormatConfig(
      resolution: resolution ?? this.resolution,
      fps: fps ?? this.fps,
      quality: quality ?? this.quality,
      compression: compression ?? this.compression,
      bitRate: bitRate ?? this.bitRate,
      bitRateControl: bitRateControl ?? this.bitRateControl,
      videoEnable: videoEnable ?? this.videoEnable,
      audioEnable: audioEnable ?? this.audioEnable,
    );
  }

  factory NvrStreamFormatConfig.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> video =
        json['Video'] is Map<String, dynamic> ? json['Video'] as Map<String, dynamic> : <String, dynamic>{};
    return NvrStreamFormatConfig(
      resolution: video['Resolution']?.toString() ?? '1080P',
      fps: _parseInt(video['FPS'], fallback: 15),
      quality: _parseInt(video['Quality'], fallback: 3).clamp(1, 6),
      compression: video['Compression']?.toString() ?? 'H.264',
      bitRate: _parseInt(video['BitRate'], fallback: 2048),
      bitRateControl: video['BitRateControl']?.toString() ?? 'VBR',
      videoEnable: json['VideoEnable'] == true || json['VideoEnable'] == 1,
      audioEnable: json['AudioEnable'] == true || json['AudioEnable'] == 1,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'VideoEnable': videoEnable,
        'AudioEnable': audioEnable,
        'Video': <String, dynamic>{
          'Resolution': resolution,
          'FPS': fps,
          'Quality': quality,
          'Compression': compression,
          'BitRate': bitRate,
          'BitRateControl': bitRateControl,
        },
      };

  static int _parseInt(Object? val, {int fallback = 0}) {
    if (val is int) return val;
    if (val is String) return int.tryParse(val) ?? fallback;
    return fallback;
  }
}

/// Configuração de codificação de vídeo e áudio por canal (`NetUse.DigitalEncode` / `Simplify.Encode`).
class NvrChannelEncodeConfig {
  final int channel;
  final NvrStreamFormatConfig mainFormat;
  final NvrStreamFormatConfig extraFormat;
  final bool smartH264;

  const NvrChannelEncodeConfig({
    required this.channel,
    required this.mainFormat,
    required this.extraFormat,
    this.smartH264 = true,
  });

  NvrChannelEncodeConfig copyWith({
    int? channel,
    NvrStreamFormatConfig? mainFormat,
    NvrStreamFormatConfig? extraFormat,
    bool? smartH264,
  }) {
    return NvrChannelEncodeConfig(
      channel: channel ?? this.channel,
      mainFormat: mainFormat ?? this.mainFormat,
      extraFormat: extraFormat ?? this.extraFormat,
      smartH264: smartH264 ?? this.smartH264,
    );
  }

  factory NvrChannelEncodeConfig.fromJson({
    required int channel,
    required Map<String, dynamic> json,
    bool smartH264 = true,
  }) {
    final Map<String, dynamic> main =
        json['MainFormat'] is Map<String, dynamic> ? json['MainFormat'] as Map<String, dynamic> : <String, dynamic>{};
    final Map<String, dynamic> extra =
        json['ExtraFormat'] is Map<String, dynamic> ? json['ExtraFormat'] as Map<String, dynamic> : <String, dynamic>{};

    return NvrChannelEncodeConfig(
      channel: channel,
      mainFormat: NvrStreamFormatConfig.fromJson(main),
      extraFormat: NvrStreamFormatConfig.fromJson(extra),
      smartH264: smartH264,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'MainFormat': mainFormat.toJson(),
        'ExtraFormat': extraFormat.toJson(),
      };
}

/// Configuração de detecção de movimento por canal (`Detect.MotionDetect`).
class NvrMotionDetectConfig {
  final int channel;
  final bool enabled;
  final int level; // 1 (Menor sensibilidade) a 6 (Maior sensibilidade)
  final bool recordEnable;
  final bool snapEnable;
  final bool buzzerEnable;
  final bool messageEnable;

  const NvrMotionDetectConfig({
    required this.channel,
    this.enabled = true,
    this.level = 4,
    this.recordEnable = true,
    this.snapEnable = true,
    this.buzzerEnable = false,
    this.messageEnable = false,
  });

  String get levelLabel => switch (level) {
        1 => '1 - Mínima (Pouco Sensível)',
        2 => '2 - Baixa',
        3 => '3 - Média / Normal',
        4 => '4 - Boa (Recomendada)',
        5 => '5 - Alta',
        6 => '6 - Máxima (Qualquer Movimento)',
        _ => '$level',
      };

  NvrMotionDetectConfig copyWith({
    int? channel,
    bool? enabled,
    int? level,
    bool? recordEnable,
    bool? snapEnable,
    bool? buzzerEnable,
    bool? messageEnable,
  }) {
    return NvrMotionDetectConfig(
      channel: channel ?? this.channel,
      enabled: enabled ?? this.enabled,
      level: level ?? this.level,
      recordEnable: recordEnable ?? this.recordEnable,
      snapEnable: snapEnable ?? this.snapEnable,
      buzzerEnable: buzzerEnable ?? this.buzzerEnable,
      messageEnable: messageEnable ?? this.messageEnable,
    );
  }

  factory NvrMotionDetectConfig.fromJson({
    required int channel,
    required Map<String, dynamic> json,
  }) {
    final Map<String, dynamic> handler =
        json['EventHandler'] is Map<String, dynamic>
            ? json['EventHandler'] as Map<String, dynamic>
            : <String, dynamic>{};

    final int rawLevel = json['Level'] is int
        ? json['Level'] as int
        : int.tryParse(json['Level']?.toString() ?? '4') ?? 4;

    return NvrMotionDetectConfig(
      channel: channel,
      enabled: json['Enable'] == true || json['Enable'] == 1,
      level: rawLevel.clamp(1, 6),
      recordEnable: handler['RecordEnable'] == true || handler['RecordEnable'] == 1,
      snapEnable: handler['SnapEnable'] == true || handler['SnapEnable'] == 1,
      buzzerEnable: handler['VoiceEnable'] == true ||
          handler['VoiceEnable'] == 1 ||
          handler['BeepEnable'] == true ||
          handler['TipEnable'] == true,
      messageEnable: handler['MessageEnable'] == true || handler['MessageEnable'] == 1,
    );
  }

  Map<String, dynamic> toJson(Map<String, dynamic> originalHandler) {
    final Map<String, dynamic> handler = Map<String, dynamic>.from(originalHandler);
    handler['RecordEnable'] = recordEnable;
    handler['SnapEnable'] = snapEnable;
    handler['VoiceEnable'] = buzzerEnable;
    handler['BeepEnable'] = buzzerEnable;
    handler['MessageEnable'] = messageEnable;

    return <String, dynamic>{
      'Enable': enabled,
      'Level': level,
      'EventHandler': handler,
    };
  }
}

/// Modo de gravação no HD do NVR (`Record`).
enum NvrRecordMode {
  manualRecord('ManualRecord', 'Contínua 24/7 (Sempre Gravar)'),
  configRecord('ConfigRecord', 'Por Evento / Detecção de Movimento'),
  closed('Closed', 'Gravação Desativada');

  final String code;
  final String label;
  const NvrRecordMode(this.code, this.label);

  static NvrRecordMode fromCode(String? code) {
    return switch (code) {
      'ManualRecord' => NvrRecordMode.manualRecord,
      'ConfigRecord' => NvrRecordMode.configRecord,
      'Closed' => NvrRecordMode.closed,
      _ => NvrRecordMode.configRecord,
    };
  }
}

/// Configuração de gravação no HD por canal (`Record.[ch]`).
class NvrRecordConfig {
  final int channel;
  final NvrRecordMode recordMode;
  final int packetLengthMinutes; // 15, 30, 60, 120 min
  final int preRecordSeconds; // 0 a 30s
  final bool redundancy;

  const NvrRecordConfig({
    required this.channel,
    this.recordMode = NvrRecordMode.configRecord,
    this.packetLengthMinutes = 60,
    this.preRecordSeconds = 20,
    this.redundancy = false,
  });

  NvrRecordConfig copyWith({
    int? channel,
    NvrRecordMode? recordMode,
    int? packetLengthMinutes,
    int? preRecordSeconds,
    bool? redundancy,
  }) {
    return NvrRecordConfig(
      channel: channel ?? this.channel,
      recordMode: recordMode ?? this.recordMode,
      packetLengthMinutes: packetLengthMinutes ?? this.packetLengthMinutes,
      preRecordSeconds: preRecordSeconds ?? this.preRecordSeconds,
      redundancy: redundancy ?? this.redundancy,
    );
  }

  factory NvrRecordConfig.fromJson({
    required int channel,
    required Map<String, dynamic> json,
  }) {
    return NvrRecordConfig(
      channel: channel,
      recordMode: NvrRecordMode.fromCode(json['RecordMode']?.toString()),
      packetLengthMinutes: _parseInt(json['PacketLength'], fallback: 60),
      preRecordSeconds: _parseInt(json['PreRecord'], fallback: 20),
      redundancy: json['Redundancy'] == true || json['Redundancy'] == 1,
    );
  }

  Map<String, dynamic> toJson(Map<String, dynamic> originalJson) {
    final Map<String, dynamic> res = Map<String, dynamic>.from(originalJson);
    res['RecordMode'] = recordMode.code;
    res['PacketLength'] = packetLengthMinutes;
    res['PreRecord'] = preRecordSeconds;
    res['Redundancy'] = redundancy;
    return res;
  }

  static int _parseInt(Object? val, {int fallback = 0}) {
    if (val is int) return val;
    if (val is String) return int.tryParse(val) ?? fallback;
    return fallback;
  }
}

/// Informações de uma partição de disco do NVR (`StorageInfo`).
class NvrStoragePartition {
  final int physicalNo;
  final int partNumber;
  final int logicSerialNo;
  final bool isCurrent;
  final int totalSpaceMb;
  final int remainSpaceMb;
  final String oldStartTime;
  final String newEndTime;
  final int status;

  const NvrStoragePartition({
    required this.physicalNo,
    required this.partNumber,
    required this.logicSerialNo,
    required this.isCurrent,
    required this.totalSpaceMb,
    required this.remainSpaceMb,
    required this.oldStartTime,
    required this.newEndTime,
    required this.status,
  });

  double get totalGb => totalSpaceMb / 1024.0;
  double get remainGb => remainSpaceMb / 1024.0;
  double get usedGb => (totalSpaceMb - remainSpaceMb) / 1024.0;
  double get usedPercent =>
      totalSpaceMb > 0 ? ((totalSpaceMb - remainSpaceMb) / totalSpaceMb) * 100.0 : 0.0;

  String get totalFormatted =>
      totalGb >= 1000 ? '${(totalGb / 1024.0).toStringAsFixed(1)} TB' : '${totalGb.toStringAsFixed(1)} GB';

  String get freeFormatted =>
      remainGb >= 1000 ? '${(remainGb / 1024.0).toStringAsFixed(1)} TB' : '${remainGb.toStringAsFixed(1)} GB';

  String get usedFormatted =>
      usedGb >= 1000 ? '${(usedGb / 1024.0).toStringAsFixed(1)} TB' : '${usedGb.toStringAsFixed(1)} GB';

  factory NvrStoragePartition.fromJson(int physicalNo, int partNo, Map<String, dynamic> json) {
    return NvrStoragePartition(
      physicalNo: physicalNo,
      partNumber: partNo,
      logicSerialNo: _parseHexOrInt(json['LogicSerialNo']),
      isCurrent: json['IsCurrent'] == true || json['IsCurrent'] == 1,
      totalSpaceMb: _parseHexOrInt(json['TotalSpace']),
      remainSpaceMb: _parseHexOrInt(json['RemainSpace']),
      oldStartTime: json['OldStartTime']?.toString() ?? '',
      newEndTime: json['NewEndTime']?.toString() ?? '',
      status: _parseHexOrInt(json['Status']),
    );
  }

  static int _parseHexOrInt(Object? val) {
    if (val is int) return val;
    if (val is String) {
      final String s = val.trim();
      if (s.toLowerCase().startsWith('0x')) {
        return int.tryParse(s.substring(2), radix: 16) ?? 0;
      }
      return int.tryParse(s) ?? 0;
    }
    return 0;
  }
}

/// Informações de um disco físico / baia de armazenamento do NVR (`StorageInfo[i]`).
class NvrPhysicalDisk {
  final int physicalNo;
  final int partNumber;
  final String modelNumber;
  final String serialNumber;
  final List<NvrStoragePartition> partitions;

  const NvrPhysicalDisk({
    required this.physicalNo,
    required this.partNumber,
    this.modelNumber = '',
    this.serialNumber = '',
    required this.partitions,
  });

  /// Espaço total somado das partições deste disco (em MB).
  int get totalSpaceMb => partitions.fold<int>(0, (int acc, NvrStoragePartition p) => acc + p.totalSpaceMb);

  /// Espaço livre somado das partições deste disco (em MB).
  int get remainSpaceMb => partitions.fold<int>(0, (int acc, NvrStoragePartition p) => acc + p.remainSpaceMb);

  int get usedSpaceMb => totalSpaceMb - remainSpaceMb;

  double get totalGb => totalSpaceMb / 1024.0;
  double get remainGb => remainSpaceMb / 1024.0;
  double get usedGb => (totalSpaceMb - remainSpaceMb) / 1024.0;

  double get usedPercent =>
      totalSpaceMb > 0 ? ((totalSpaceMb - remainSpaceMb) / totalSpaceMb) * 100.0 : 0.0;

  String get totalFormatted =>
      totalGb >= 1000 ? '${(totalGb / 1024.0).toStringAsFixed(1)} TB' : '${totalGb.toStringAsFixed(1)} GB';

  String get freeFormatted =>
      remainGb >= 1000 ? '${(remainGb / 1024.0).toStringAsFixed(1)} TB' : '${remainGb.toStringAsFixed(1)} GB';

  String get usedFormatted =>
      usedGb >= 1000 ? '${(usedGb / 1024.0).toStringAsFixed(1)} TB' : '${usedGb.toStringAsFixed(1)} GB';

  /// Indica se o disco está formatado com capacidade utilizável.
  bool get isMounted => totalSpaceMb > 0;

  /// Indica se este disco contém a partição ativa de gravação.
  bool get isCurrent => partitions.any((NvrStoragePartition p) => p.isCurrent);

  /// Partição primária ativa ou primeira partição do disco
  NvrStoragePartition? get primaryPartition =>
      partitions.where((NvrStoragePartition p) => p.isCurrent).firstOrNull ?? partitions.firstOrNull;

  /// Status descritivo do disco para exibição na UI
  String get statusDescription {
    if (isCurrent) return 'Gravando (Ativo)';
    if (isMounted) return 'Montado / Normal';
    return 'Não Formatado ou Sem Mídia';
  }

  factory NvrPhysicalDisk.fromJson(Map<String, dynamic> json) {
    final int physNo = json['PlysicalNo'] is int
        ? json['PlysicalNo'] as int
        : int.tryParse(json['PlysicalNo']?.toString() ?? '0') ?? 0;
    final int partNo = json['PartNumber'] is int
        ? json['PartNumber'] as int
        : int.tryParse(json['PartNumber']?.toString() ?? '0') ?? 0;
    final String model = json['ModelNumber']?.toString() ?? '';
    final String sn = json['SerialNumber']?.toString() ?? '';

    final List<NvrStoragePartition> parts = <NvrStoragePartition>[];
    final Object? rawParts = json['Partition'];
    if (rawParts is List) {
      for (final Object? p in rawParts) {
        if (p is Map<String, dynamic>) {
          parts.add(NvrStoragePartition.fromJson(physNo, partNo, p));
        }
      }
    }

    return NvrPhysicalDisk(
      physicalNo: physNo,
      partNumber: partNo,
      modelNumber: model,
      serialNumber: sn,
      partitions: parts,
    );
  }
}

/// Informações de armazenamento e discos do NVR (`StorageInfo`).
class NvrStorageInfo {
  final List<NvrPhysicalDisk> disks;

  const NvrStorageInfo({required this.disks});

  List<NvrStoragePartition> get partitions =>
      disks.expand((NvrPhysicalDisk d) => d.partitions).toList();

  int get diskCount => disks.length;
  int get mountedDiskCount => disks.where((NvrPhysicalDisk d) => d.isMounted).length;

  int get totalMb => disks.fold<int>(0, (int acc, NvrPhysicalDisk d) => acc + d.totalSpaceMb);
  int get remainMb => disks.fold<int>(0, (int acc, NvrPhysicalDisk d) => acc + d.remainSpaceMb);
  int get usedMb => totalMb - remainMb;

  double get usedPercent => totalMb > 0 ? (usedMb / totalMb) * 100.0 : 0.0;

  String get totalFormatted =>
      (totalMb / 1024.0) >= 1000
          ? '${(totalMb / (1024.0 * 1024.0)).toStringAsFixed(2)} TB'
          : '${(totalMb / 1024.0).toStringAsFixed(1)} GB';

  String get freeFormatted =>
      (remainMb / 1024.0) >= 1000
          ? '${(remainMb / (1024.0 * 1024.0)).toStringAsFixed(2)} TB'
          : '${(remainMb / 1024.0).toStringAsFixed(1)} GB';

  factory NvrStorageInfo.fromJson(List<dynamic> list) {
    final List<NvrPhysicalDisk> disks = <NvrPhysicalDisk>[];
    for (final Object? dev in list) {
      if (dev is Map<String, dynamic>) {
        disks.add(NvrPhysicalDisk.fromJson(dev));
      }
    }
    return NvrStorageInfo(disks: disks);
  }
}

/// Configurações de rede IP do NVR (`NetWork.NetCommon`).
class NvrNetworkConfig {
  final String hostName;
  final String hostIp;
  final String submask;
  final String gateway;
  final int tcpPort;
  final int httpPort;
  final int sslPort;
  final int udpPort;
  final String mac;
  final String transferPlan;
  final bool useHsDownload;

  const NvrNetworkConfig({
    required this.hostName,
    required this.hostIp,
    required this.submask,
    required this.gateway,
    this.tcpPort = 34567,
    this.httpPort = 80,
    this.sslPort = 8443,
    this.udpPort = 34568,
    required this.mac,
    this.transferPlan = 'Quality',
    this.useHsDownload = true,
  });

  NvrNetworkConfig copyWith({
    String? hostName,
    String? hostIp,
    String? submask,
    String? gateway,
    int? tcpPort,
    int? httpPort,
    int? sslPort,
    int? udpPort,
    String? mac,
    String? transferPlan,
    bool? useHsDownload,
  }) {
    return NvrNetworkConfig(
      hostName: hostName ?? this.hostName,
      hostIp: hostIp ?? this.hostIp,
      submask: submask ?? this.submask,
      gateway: gateway ?? this.gateway,
      tcpPort: tcpPort ?? this.tcpPort,
      httpPort: httpPort ?? this.httpPort,
      sslPort: sslPort ?? this.sslPort,
      udpPort: udpPort ?? this.udpPort,
      mac: mac ?? this.mac,
      transferPlan: transferPlan ?? this.transferPlan,
      useHsDownload: useHsDownload ?? this.useHsDownload,
    );
  }

  factory NvrNetworkConfig.fromJson(Map<String, dynamic> json) {
    return NvrNetworkConfig(
      hostName: json['HostName']?.toString() ?? 'NVR-Master',
      hostIp: _parseHexIp(json['HostIP']),
      submask: _parseHexIp(json['Submask'] ?? json['SubMask']),
      gateway: _parseHexIp(json['GateWay'] ?? json['Gateway']),
      tcpPort: _parseInt(json['TCPPort'], fallback: 34567),
      httpPort: _parseInt(json['HttpPort'], fallback: 80),
      sslPort: _parseInt(json['SSLPort'], fallback: 8443),
      udpPort: _parseInt(json['UDPPort'], fallback: 34568),
      mac: json['MAC']?.toString() ?? '',
      transferPlan: json['TransferPlan']?.toString() ?? 'Quality',
      useHsDownload: json['UseHSDownLoad'] == true || json['UseHSDownLoad'] == 1,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'HostName': hostName,
        'HostIP': _ipToHex(hostIp),
        'Submask': _ipToHex(submask),
        'GateWay': _ipToHex(gateway),
        'TCPPort': tcpPort,
        'HttpPort': httpPort,
        'SSLPort': sslPort,
        'UDPPort': udpPort,
        'MAC': mac,
        'TransferPlan': transferPlan,
        'UseHSDownLoad': useHsDownload,
      };

  static String _parseHexIp(Object? val) {
    if (val is! String) return '10.0.0.10';
    final String s = val.trim();
    if (!s.toLowerCase().startsWith('0x')) return s;
    final int? num = int.tryParse(s.substring(2), radix: 16);
    if (num == null) return s;
    return '${num & 0xFF}.${(num >> 8) & 0xFF}.${(num >> 16) & 0xFF}.${(num >> 24) & 0xFF}';
  }

  static String _ipToHex(String ip) {
    final List<String> parts = ip.split('.');
    if (parts.length != 4) return '0x0A00000A';
    final int b0 = int.tryParse(parts[0]) ?? 0;
    final int b1 = int.tryParse(parts[1]) ?? 0;
    final int b2 = int.tryParse(parts[2]) ?? 0;
    final int b3 = int.tryParse(parts[3]) ?? 0;
    final int val = (b0 & 0xFF) | ((b1 & 0xFF) << 8) | ((b2 & 0xFF) << 16) | ((b3 & 0xFF) << 24);
    return '0x${val.toRadixString(16).padLeft(8, '0').toUpperCase()}';
  }

  static int _parseInt(Object? val, {int fallback = 0}) {
    if (val is int) return val;
    if (val is String) return int.tryParse(val) ?? fallback;
    return fallback;
  }
}

/// Configurações gerais e de localização do NVR (`General.General` & `General.Location`).
class NvrGeneralConfig {
  final String machineName;
  final String videoFormat; // NTSC (30 FPS), PAL (25 FPS)
  final String overwrite; // OverWrite, StopRecord
  final String dateFormat; // YYMMDD, YYYYMMDD, DDMMYY
  final String dateSeparator; // -, /
  final int autoLogoutMinutes;

  const NvrGeneralConfig({
    this.machineName = 'LocalHost',
    this.videoFormat = 'NTSC',
    this.overwrite = 'OverWrite',
    this.dateFormat = 'YYMMDD',
    this.dateSeparator = '-',
    this.autoLogoutMinutes = 0,
  });

  bool get isOverWriteEnabled => overwrite == 'OverWrite';

  NvrGeneralConfig copyWith({
    String? machineName,
    String? videoFormat,
    String? overwrite,
    String? dateFormat,
    String? dateSeparator,
    int? autoLogoutMinutes,
  }) {
    return NvrGeneralConfig(
      machineName: machineName ?? this.machineName,
      videoFormat: videoFormat ?? this.videoFormat,
      overwrite: overwrite ?? this.overwrite,
      dateFormat: dateFormat ?? this.dateFormat,
      dateSeparator: dateSeparator ?? this.dateSeparator,
      autoLogoutMinutes: autoLogoutMinutes ?? this.autoLogoutMinutes,
    );
  }

  factory NvrGeneralConfig.fromJson({
    required Map<String, dynamic> general,
    required Map<String, dynamic> location,
  }) {
    return NvrGeneralConfig(
      machineName: general['MachineName']?.toString() ?? 'LocalHost',
      overwrite: general['OverWrite']?.toString() ?? 'OverWrite',
      autoLogoutMinutes: _parseInt(general['AutoLogout'], fallback: 0),
      videoFormat: location['VideoFormat']?.toString() ?? 'NTSC',
      dateFormat: location['DateFormat']?.toString() ?? 'YYMMDD',
      dateSeparator: location['DateSeparator']?.toString() ?? '-',
    );
  }

  static int _parseInt(Object? val, {int fallback = 0}) {
    if (val is int) return val;
    if (val is String) return int.tryParse(val) ?? fallback;
    return fallback;
  }
}
