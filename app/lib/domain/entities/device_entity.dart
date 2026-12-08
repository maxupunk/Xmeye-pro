import 'device_kind.dart';

export 'device_kind.dart';

/// Qualidade do fluxo de vídeo (Main Stream HD = 0, Extra Stream SD = 1).
enum StreamQuality {
  hdMain(0, 'HD'),
  sdExtra(1, 'SD');

  final int streamIndex;
  final String label;
  const StreamQuality(this.streamIndex, this.label);
}

/// Comandos PTZ suportados pelo protocolo `OPPTZControl` (`msg_id = 1400`).
enum PtzCommand {
  directionUp('DirectionUp'),
  directionDown('DirectionDown'),
  directionLeft('DirectionLeft'),
  directionRight('DirectionRight'),
  directionLeftUp('DirectionLeftUp'),
  directionRightUp('DirectionRightUp'),
  directionLeftDown('DirectionLeftDown'),
  directionRightDown('DirectionRightDown'),
  zoomWide('ZoomWide'),
  zoomTile('ZoomTile'),
  focusNear('FocusNear'),
  focusFar('FocusFar'),
  irisSmall('IrisSmall'),
  irisLarge('IrisLarge'),
  setPreset('SetPreset'),
  gotoPreset('GotoPreset'),
  clearPreset('ClearPreset');

  final String protocolName;
  const PtzCommand(this.protocolName);
}

/// Representa um canal individual de um NVR/DVR/IPC.
class ChannelEntity {
  final int index; // 0-indexed (0..N-1)
  final String name;
  final bool isDualLens; // true se o canal for câmera de lente dupla (dual sensor vertical)
  final bool isPtzPanInverted; // Inverte horizontal (Esq/Dir) no PTZ
  final bool isPtzTiltInverted; // Inverte vertical (Cima/Baixo) no PTZ

  const ChannelEntity({
    required this.index,
    required this.name,
    this.isDualLens = false,
    this.isPtzPanInverted = false,
    this.isPtzTiltInverted = false,
  });

  int get displayNumber => index + 1;

  String get codeLabel =>
      'CH-${displayNumber.toString().padLeft(2, '0')}';

  /// Ajusta o comando PTZ caso o canal possua inversão geométrica configurada.
  PtzCommand adjustPtzCommand(PtzCommand original) {
    PtzCommand cmd = original;
    if (isPtzPanInverted) {
      cmd = switch (cmd) {
        PtzCommand.directionLeft => PtzCommand.directionRight,
        PtzCommand.directionRight => PtzCommand.directionLeft,
        PtzCommand.directionLeftUp => PtzCommand.directionRightUp,
        PtzCommand.directionRightUp => PtzCommand.directionLeftUp,
        PtzCommand.directionLeftDown => PtzCommand.directionRightDown,
        PtzCommand.directionRightDown => PtzCommand.directionLeftDown,
        _ => cmd,
      };
    }
    if (isPtzTiltInverted) {
      cmd = switch (cmd) {
        PtzCommand.directionUp => PtzCommand.directionDown,
        PtzCommand.directionDown => PtzCommand.directionUp,
        PtzCommand.directionLeftUp => PtzCommand.directionLeftDown,
        PtzCommand.directionRightUp => PtzCommand.directionRightDown,
        PtzCommand.directionLeftDown => PtzCommand.directionLeftUp,
        PtzCommand.directionRightDown => PtzCommand.directionRightUp,
        _ => cmd,
      };
    }
    return cmd;
  }

  ChannelEntity copyWith({
    int? index,
    String? name,
    bool? isDualLens,
    bool? isPtzPanInverted,
    bool? isPtzTiltInverted,
  }) {
    return ChannelEntity(
      index: index ?? this.index,
      name: name ?? this.name,
      isDualLens: isDualLens ?? this.isDualLens,
      isPtzPanInverted: isPtzPanInverted ?? this.isPtzPanInverted,
      isPtzTiltInverted: isPtzTiltInverted ?? this.isPtzTiltInverted,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'index': index,
    'name': name,
    'isDualLens': isDualLens,
    'isPtzPanInverted': isPtzPanInverted,
    'isPtzTiltInverted': isPtzTiltInverted,
  };

  factory ChannelEntity.fromJson(Map<String, dynamic> json) {
    final int idx = json['index'] is int ? json['index'] as int : 0;
    final String rawName = json['name'] is String ? json['name'] as String : '';
    final bool dual =
        json['isDualLens'] is bool ? json['isDualLens'] as bool : false;
    final bool panInvert =
        json['isPtzPanInverted'] is bool ? json['isPtzPanInverted'] as bool : false;
    final bool tiltInvert =
        json['isPtzTiltInverted'] is bool ? json['isPtzTiltInverted'] as bool : false;
    return ChannelEntity(
      index: idx,
      name: rawName.isEmpty ? 'CANAL ${idx + 1}' : rawName,
      isDualLens: dual,
      isPtzPanInverted: panInvert,
      isPtzTiltInverted: tiltInvert,
    );
  }
}

/// Representa um dispositivo local (NVR, DVR ou IPC) salvo na aplicação.
class DeviceEntity {
  final String id;
  final String name;
  final String host;
  final int tcpPort;
  final int rtspPort;
  final String username;
  final String password;
  final String serialNumber;
  final String deviceType;
  final int channelCount;
  final List<ChannelEntity> channels;
  final bool isOnline;

  const DeviceEntity({
    required this.id,
    required this.name,
    required this.host,
    this.tcpPort = 34567,
    this.rtspPort = 554,
    this.username = 'admin',
    this.password = '',
    this.serialNumber = '',
    this.deviceType = 'NVR',
    this.channelCount = 1,
    this.channels = const [],
    this.isOnline = false,
  });

  /// Categoria funcional (NVR, DVR ou Câmera IP) usada pela interface.
  DeviceKind get kind =>
      DeviceKind.resolve(deviceType: deviceType, channelCount: channelCount);

  /// `true` quando o dispositivo expõe mais de um canal de vídeo.
  bool get isMultiChannel => channelCount > 1;

  List<ChannelEntity> get effectiveChannels {
    final int targetCount = channelCount < 1
        ? (channels.isNotEmpty ? channels.length : 1)
        : channelCount;
    if (channels.length == targetCount) {
      bool ordered = true;
      for (int i = 0; i < targetCount; i++) {
        if (channels[i].index != i) {
          ordered = false;
          break;
        }
      }
      if (ordered) {
        return channels;
      }
    }
    return List<ChannelEntity>.generate(
      targetCount,
      (int idx) {
        for (final ChannelEntity ch in channels) {
          if (ch.index == idx) {
            return ch;
          }
        }
        return ChannelEntity(index: idx, name: 'CANAL ${idx + 1}');
      },
    );
  }

  /// Mescla a lista de canais retornada pelo NVR (`ChannelTitle`) preservando
  /// as preferências locais configuradas pelo usuário em cada canal (`isDualLens`,
  /// `isPtzPanInverted` e `isPtzTiltInverted`).
  List<ChannelEntity> mergeRemoteChannels(
    List<ChannelEntity> remoteChannels, {
    int? remoteChannelCount,
  }) {
    final Map<int, ChannelEntity> existingByIndex = <int, ChannelEntity>{
      for (final ChannelEntity ch in channels) ch.index: ch,
    };
    final int count = remoteChannelCount != null && remoteChannelCount > 0
        ? remoteChannelCount
        : (remoteChannels.isNotEmpty
            ? remoteChannels.length
            : (channelCount > 0 ? channelCount : 1));

    return List<ChannelEntity>.generate(count, (int idx) {
      ChannelEntity? remote;
      for (final ChannelEntity r in remoteChannels) {
        if (r.index == idx) {
          remote = r;
          break;
        }
      }
      final ChannelEntity? local = existingByIndex[idx];
      final String resolvedName =
          (remote != null && remote.name.trim().isNotEmpty)
              ? remote.name.trim()
              : (local != null && local.name.trim().isNotEmpty
                  ? local.name.trim()
                  : 'CANAL ${idx + 1}');

      return ChannelEntity(
        index: idx,
        name: resolvedName,
        isDualLens: (local?.isDualLens ?? false) || (remote?.isDualLens ?? false),
        isPtzPanInverted:
            (local?.isPtzPanInverted ?? false) || (remote?.isPtzPanInverted ?? false),
        isPtzTiltInverted:
            (local?.isPtzTiltInverted ?? false) || (remote?.isPtzTiltInverted ?? false),
      );
    });
  }

  DeviceEntity copyWith({
    String? id,
    String? name,
    String? host,
    int? tcpPort,
    int? rtspPort,
    String? username,
    String? password,
    String? serialNumber,
    String? deviceType,
    int? channelCount,
    List<ChannelEntity>? channels,
    bool? isOnline,
  }) {
    return DeviceEntity(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      tcpPort: tcpPort ?? this.tcpPort,
      rtspPort: rtspPort ?? this.rtspPort,
      username: username ?? this.username,
      password: password ?? this.password,
      serialNumber: serialNumber ?? this.serialNumber,
      deviceType: deviceType ?? this.deviceType,
      channelCount: channelCount ?? this.channelCount,
      channels: channels ?? this.channels,
      isOnline: isOnline ?? this.isOnline,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'tcpPort': tcpPort,
    'rtspPort': rtspPort,
    'username': username,
    'password': password,
    'serialNumber': serialNumber,
    'deviceType': deviceType,
    'channelCount': channelCount,
    'channels': channels.map((ChannelEntity c) => c.toJson()).toList(),
    'isOnline': isOnline,
  };

  factory DeviceEntity.fromJson(Map<String, dynamic> json) {
    final List<ChannelEntity> parsedChannels = <ChannelEntity>[];
    if (json['channels'] is List) {
      for (final Object? item in json['channels'] as List<Object?>) {
        if (item is Map<String, dynamic>) {
          parsedChannels.add(ChannelEntity.fromJson(item));
        }
      }
    }
    return DeviceEntity(
      id: json['id'] is String ? json['id'] as String : '',
      name: json['name'] is String ? json['name'] as String : 'Dispositivo',
      host: json['host'] is String ? json['host'] as String : '',
      tcpPort: json['tcpPort'] is int ? json['tcpPort'] as int : 34567,
      rtspPort: json['rtspPort'] is int ? json['rtspPort'] as int : 554,
      username: json['username'] is String ? json['username'] as String : 'admin',
      password: json['password'] is String ? json['password'] as String : '',
      serialNumber:
          json['serialNumber'] is String ? json['serialNumber'] as String : '',
      deviceType:
          json['deviceType'] is String ? json['deviceType'] as String : 'NVR',
      channelCount: json['channelCount'] is int ? json['channelCount'] as int : 1,
      channels: parsedChannels,
      isOnline: json['isOnline'] is bool ? json['isOnline'] as bool : false,
    );
  }
}

/// Dispositivo descoberto na rede local via broadcast UDP `34569` (`msg_id = 1530/1531`).
class DiscoveredDevice {
  final String hostIp;
  final String hostName;
  final int tcpPort;
  final int httpPort;
  final String macAddress;
  final String serialNumber;
  final int channelCount;

  const DiscoveredDevice({
    required this.hostIp,
    required this.hostName,
    required this.tcpPort,
    required this.httpPort,
    required this.macAddress,
    required this.serialNumber,
    required this.channelCount,
  });

  /// Categoria deduzida antes do login (a resposta de busca não traz o tipo
  /// textual, apenas a quantidade de canais).
  DeviceKind get kind =>
      DeviceKind.resolve(deviceType: '', channelCount: channelCount);
}

/// Tipo de gravação de vídeo NVR compatível com Xiongmai NetSDK (`RecordInfo`).
enum RecordingType {
  /// Gravação regular contínua programada (marcador `[R]`).
  regular,

  /// Gravação acionada por detecção de movimento (marcador `[M]`).
  motion,

  /// Gravação acionada por sensor ou entrada de alarme (marcador `[A]`).
  alarm,

  /// Gravação manual ou comando (marcador `[H]` ou `[C]`).
  manual;

  String get label {
    switch (this) {
      case RecordingType.regular:
        return 'Contínua';
      case RecordingType.motion:
        return 'Movimento';
      case RecordingType.alarm:
        return 'Alarme';
      case RecordingType.manual:
        return 'Manual';
    }
  }
}

/// Segmento de gravação retornado por `OPFileQuery` (`msg_id = 1440/1441`).
class RecordingSegment {
  final int channel;
  final String fileName;
  final DateTime beginTime;
  final DateTime endTime;
  final int fileLengthKb;

  const RecordingSegment({
    required this.channel,
    required this.fileName,
    required this.beginTime,
    required this.endTime,
    required this.fileLengthKb,
  });

  Duration get duration => endTime.difference(beginTime);

  double get sizeMegabytes => fileLengthKb / 1024.0;

  /// Tipo de gravação deduzido a partir da nomenclatura padrão Xiongmai.
  RecordingType get type {
    final String fn = fileName.toUpperCase();
    if (fn.contains('[M]')) {
      return RecordingType.motion;
    }
    if (fn.contains('[A]')) {
      return RecordingType.alarm;
    }
    if (fn.contains('[H]') || fn.contains('[C]')) {
      return RecordingType.manual;
    }
    return RecordingType.regular;
  }

  bool get isMotion => type == RecordingType.motion;
  bool get isAlarm => type == RecordingType.alarm;
  bool get isRegular => type == RecordingType.regular;
}

