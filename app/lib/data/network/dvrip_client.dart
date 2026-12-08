import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/result.dart';
import '../../core/utils/sofia_md5.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/entities/nvr_config_entities.dart';
import '../../domain/repositories/i_device_repository.dart';
import '../protocol/dvrip_packet.dart';

/// Cliente TCP nativo para o protocolo Xiongmai DVRIP / NetSurveillance (porta padrão 34567).
class DvripClient {
  final String host;
  final int port;
  final Duration timeout;
  final Duration keepAliveInterval;

  Socket? _socket;
  StreamSubscription<Uint8List>? _subscription;
  Timer? _keepAliveTimer;
  final DvripStreamFramer _framer = DvripStreamFramer();
  final StreamController<DvripPacket> _packetController =
      StreamController<DvripPacket>.broadcast();

  int _sessionId = 0;
  int _sequence = 0;
  bool _isConnected = false;

  DvripClient({
    required this.host,
    this.port = 34567,
    this.timeout = const Duration(seconds: 6),
    this.keepAliveInterval = const Duration(seconds: 12),
  });

  int get sessionId => _sessionId;
  bool get isConnected => _isConnected;
  Stream<DvripPacket> get packetStream => _packetController.stream;

  String get sessionHex => '0x${_sessionId.toRadixString(16).padLeft(8, '0')}';

  /// Associa este socket de dados a um `SessionID` já autenticado no socket de controle
  /// (usado pelos comandos `OPMonitor` 1413 e `OPPlayBack` 1424).
  void attachSession(int existingSessionId) {
    _sessionId = existingSessionId;
  }

  /// Abre o socket TCP com o NVR/IPC.
  Future<Result<void>> connect() async {
    if (_isConnected && _socket != null) {
      return const Success<void>(null);
    }
    try {
      final Socket sock = await Socket.connect(host, port, timeout: timeout);
      sock.setOption(SocketOption.tcpNoDelay, true);
      _socket = sock;
      _isConnected = true;
      _framer.clear();

      _subscription = sock.listen(
        (Uint8List data) {
          final List<DvripPacket> packets = _framer.addChunk(data);
          for (final DvripPacket pkt in packets) {
            if (!_packetController.isClosed) {
              _packetController.add(pkt);
            }
          }
        },
        onError: (_) => _handleDisconnect(),
        onDone: _handleDisconnect,
        cancelOnError: false,
      );
      return const Success<void>(null);
    } catch (e) {
      _handleDisconnect();
      return Failure<void>('Falha ao conectar em $host:$port ($e)', e);
    }
  }

  /// Autenticaapenas a sessão de controle (`msg_id = 1000 -> 1001`) sem consultar `ChannelTitle`.
  Future<Result<int>> loginSessionOnly({
    required String username,
    required String password,
  }) async {
    final Result<void> connRes = await connect();
    if (connRes is Failure<void>) {
      return Failure<int>(connRes.message, connRes.cause);
    }
    try {
      final String hashedPassword = DvripCryptoUtils.sofiaMd5(password);
      final Map<String, dynamic> loginBody = <String, dynamic>{
        'EncryptType': 'MD5',
        'LoginType': 'DVRIP-Web',
        'PassWord': hashedPassword,
        'UserName': username,
      };
      final Result<DvripPacket> loginResp = await sendAndWait(
        messageId: 1000,
        expectedResponseIds: const <int>{1001},
        body: loginBody,
      );
      if (loginResp is Failure<DvripPacket>) {
        return Failure<int>(loginResp.message, loginResp.cause);
      }
      final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
        loginResp.dataOrNull!.payload,
      );
      if (json == null) {
        return const Failure<int>('Resposta de login inválida do NVR.');
      }
      final int ret = json['Ret'] is int ? json['Ret'] as int : 0;
      if (ret != 100) {
        return Failure<int>(_describeLoginError(ret));
      }
      _sessionId =
          _parseHexInt(json['SessionID']) ?? loginResp.dataOrNull!.sessionId;
      _startKeepAliveTimer();
      return Success<int>(_sessionId);
    } catch (e) {
      return Failure<int>('Erro durante login DVRIP: $e', e);
    }
  }

  /// Autentica no NVR via Sofia MD5 (`msg_id = 1000/1001`) e carrega `SystemInfo` + `ChannelTitle`.
  Future<Result<DvripSessionInfo>> loginAndFetchInfo({
    required String username,
    required String password,
  }) async {
    final Result<void> connRes = await connect();
    if (connRes is Failure<void>) {
      return Failure<DvripSessionInfo>(connRes.message, connRes.cause);
    }

    try {
      final String hashedPassword = DvripCryptoUtils.sofiaMd5(password);
      final Map<String, dynamic> loginBody = <String, dynamic>{
        'EncryptType': 'MD5',
        'LoginType': 'DVRIP-Web',
        'PassWord': hashedPassword,
        'UserName': username,
      };

      final Result<DvripPacket> loginResp = await sendAndWait(
        messageId: 1000,
        expectedResponseIds: const <int>{1001},
        body: loginBody,
      );
      if (loginResp is Failure<DvripPacket>) {
        return Failure<DvripSessionInfo>(loginResp.message, loginResp.cause);
      }

      final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
        loginResp.dataOrNull!.payload,
      );
      if (json == null) {
        return const Failure<DvripSessionInfo>(
          'Resposta de login inválida do NVR.',
        );
      }

      final int ret = json['Ret'] is int ? json['Ret'] as int : 0;
      if (ret != 100) {
        return Failure<DvripSessionInfo>(_describeLoginError(ret));
      }

      _sessionId =
          _parseHexInt(json['SessionID']) ?? loginResp.dataOrNull!.sessionId;
      int channelNum = json['ChannelNum'] is int
          ? json['ChannelNum'] as int
          : 0;
      final String rawDeviceType =
          (json['DeviceType'] ?? json['DeviceType '] ?? 'NVR')
              .toString()
              .trim();

      _startKeepAliveTimer();

      // Consulta SystemInfo (1020 -> 1021) para obter SerialNo e DigChannel/VideoInChannel
      String serialNumber = '';
      final Result<DvripPacket> sysResp = await sendAndWait(
        messageId: 1020,
        expectedResponseIds: const <int>{1021},
        body: <String, dynamic>{'Name': 'SystemInfo', 'SessionID': sessionHex},
      );
      if (sysResp is Success<DvripPacket>) {
        final Map<String, dynamic>? sysJson = DvripCryptoUtils.tryParseJsonMap(
          sysResp.value.payload,
        );
        final Object? sysInfoObj = sysJson?['SystemInfo'];
        if (sysInfoObj is Map<String, dynamic>) {
          if (sysInfoObj['SerialNo'] is String) {
            serialNumber = sysInfoObj['SerialNo'] as String;
          }
          final int digCh = sysInfoObj['DigChannel'] is int
              ? sysInfoObj['DigChannel'] as int
              : 0;
          final int vidCh = sysInfoObj['VideoInChannel'] is int
              ? sysInfoObj['VideoInChannel'] as int
              : 0;
          if (channelNum <= 0 && (digCh + vidCh) > 0) {
            channelNum = digCh + vidCh;
          }
        }
      }

      final int effectiveFallback = channelNum > 0 ? channelNum : 1;

      // Consulta ChannelTitle (1048 -> 1049)
      final List<ChannelEntity> channels = await _fetchChannelTitles(
        effectiveFallback,
      );

      return Success<DvripSessionInfo>(
        DvripSessionInfo(
          sessionId: _sessionId,
          channelCount: channels.length,
          deviceType: rawDeviceType.isEmpty ? 'NVR' : rawDeviceType,
          serialNumber: serialNumber,
          channels: channels,
        ),
      );
    } catch (e) {
      return Failure<DvripSessionInfo>('Erro durante login DVRIP: $e', e);
    }
  }

  static String _describeLoginError(int ret) {
    return switch (ret) {
      201 => 'Acesso negado pelo NVR (Ret=201).',
      202 => 'Usuário já conectado no limite máximo (Ret=202).',
      204 =>
        'Usuário não existe no NVR (Ret=204). Verifique o nome de usuário.',
      205 => 'Senha incorreta ou usuário inválido (Ret=205). Verifique as credenciais.',
      206 => 'Conta temporariamente bloqueada no NVR por tentativas inválidas (Ret=206).',
      _ =>
        'Autenticação recusada pelo NVR (código Ret=$ret). Verifique usuário e senha.',
    };
  }

  Future<List<ChannelEntity>> _fetchChannelTitles(int fallbackCount) async {
    final Result<DvripPacket> titleResp = await sendAndWait(
      messageId: 1048,
      expectedResponseIds: const <int>{1049},
      body: <String, dynamic>{'Name': 'ChannelTitle', 'SessionID': sessionHex},
    );

    if (titleResp is Success<DvripPacket>) {
      final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
        titleResp.value.payload,
      );
      final Object? rawList = json?['ChannelTitle'];
      if (rawList is List && rawList.isNotEmpty) {
        final List<ChannelEntity> list = <ChannelEntity>[];
        for (int i = 0; i < rawList.length; i++) {
          final String title = rawList[i]?.toString().trim() ?? '';
          list.add(
            ChannelEntity(
              index: i,
              name: title.isEmpty ? 'CANAL ${i + 1}' : title,
            ),
          );
        }
        return list;
      }
    }

    return List<ChannelEntity>.generate(
      fallbackCount,
      (int idx) => ChannelEntity(index: idx, name: 'CANAL ${idx + 1}'),
    );
  }

  /// Envia comando de controle PTZ (`msg_id = 1400`) serializado na fila FIFO.
  Future<Result<void>> sendPtz({
    required int channel,
    required PtzCommand command,
    int step = 4,
    int preset = -1,
    bool stop = false,
  }) async {
    if (!_isConnected || _socket == null) {
      return const Failure<void>('Sessão DVRIP desconectada.');
    }
    return _enqueueCommand(() async {
      try {
        final int validSpeed = step <= 0 ? 4 : step.clamp(1, 8);
        final Map<String, dynamic> body = <String, dynamic>{
          'Name': 'OPPTZControl',
          'SessionID': sessionHex,
          'OPPTZControl': <String, dynamic>{
            'Command': command.protocolName,
            'Parameter': <String, dynamic>{
              'AUX': <String, dynamic>{'Number': 0, 'Status': 'On'},
              'Channel': channel,
              'MenuOpts': 'Enter',
              'POINT': <String, dynamic>{
                'bottom': 0,
                'left': 0,
                'right': 0,
                'top': 0,
              },
              'Pattern': 'SetBegin',
              'Preset': stop ? 65535 : preset,
              'Step': validSpeed,
              'Tour': 0,
            },
          },
        };
        await sendJson(messageId: 1400, body: body);
        return const Success<void>(null);
      } catch (e) {
        return Failure<void>('Erro ao enviar comando PTZ: $e', e);
      }
    });
  }

  /// Consulta parâmetros de imagem da câmera do canal (`Camera.Param.[ch]`),
  /// como espelhamento horizontal (`PictureMirror`) e inversão vertical (`PictureFlip`).
  Future<Result<Map<String, dynamic>>> fetchCameraParam(int channel) async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1042,
      expectedResponseIds: const <int>{1043},
      body: <String, dynamic>{
        'Name': 'Camera.Param.[$channel]',
        'SessionID': sessionHex,
      },
    );
    if (resp is Failure<DvripPacket>) {
      return Failure<Map<String, dynamic>>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    final Object? data = json?['Camera.Param.[$channel]'];
    if (data is Map<String, dynamic>) {
      return Success<Map<String, dynamic>>(data);
    }
    return const Failure<Map<String, dynamic>>(
      'Parâmetros de imagem da câmera indisponíveis.',
    );
  }

  /// Busca arquivos de gravação no HD do NVR (`OPFileQuery`, `msg_id = 1440 -> 1441`).
  Future<Result<List<RecordingSegment>>> queryRecordings({
    required int channel,
    required DateTime date,
  }) async {
    if (!_isConnected || _socket == null) {
      return const Failure<List<RecordingSegment>>(
        'Sessão DVRIP desconectada.',
      );
    }

    final String dayStr =
        '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';

    final Map<String, dynamic> body = <String, dynamic>{
      'Name': 'OPFileQuery',
      'SessionID': sessionHex,
      'OPFileQuery': <String, dynamic>{
        'BeginTime': '$dayStr 00:00:00',
        'Channel': channel,
        'DriverTypeMask': '0x0000FFFF',
        'EndTime': '$dayStr 23:59:59',
        'Event': '*',
        'StreamType': '0x00000000',
        'Type': 'h264',
      },
    };

    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1440,
      expectedResponseIds: const <int>{1441},
      body: body,
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<List<RecordingSegment>>(resp.message, resp.cause);
    }

    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (json == null) {
      return const Success<List<RecordingSegment>>(<RecordingSegment>[]);
    }

    final Object? rawItems = json['OPFileQuery'];
    if (rawItems is! List) {
      return const Success<List<RecordingSegment>>(<RecordingSegment>[]);
    }

    final List<RecordingSegment> segments = <RecordingSegment>[];
    for (final Object? item in rawItems) {
      if (item is Map<String, dynamic>) {
        final String fileName = item['FileName'] is String
            ? item['FileName'] as String
            : '';
        final DateTime? begin = _tryParseDvrDate(item['BeginTime']);
        final DateTime? end = _tryParseDvrDate(item['EndTime']);
        final int lengthKb = _parseHexInt(item['FileLength']) ?? 0;

        if (fileName.isNotEmpty && begin != null && end != null) {
          segments.add(
            RecordingSegment(
              channel: channel,
              fileName: fileName,
              beginTime: begin,
              endTime: end,
              fileLengthKb: lengthKb,
            ),
          );
        }
      }
    }

    segments.sort(
      (RecordingSegment a, RecordingSegment b) =>
          a.beginTime.compareTo(b.beginTime),
    );
    return Success<List<RecordingSegment>>(segments);
  }

  final Map<String, Map<String, dynamic>> _rawConfigs =
      <String, Map<String, dynamic>>{};
  final Map<int, String> _channelEncodeConfigKey = <int, String>{};

  /// Consulta informações do sistema (`SystemInfo`, `msg_id = 1020 -> 1021`).
  Future<Result<NvrSystemInfo>> fetchNvrSystemInfo() async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1020,
      expectedResponseIds: const <int>{1021},
      body: <String, dynamic>{'Name': 'SystemInfo', 'SessionID': sessionHex},
    );
    if (resp is Failure<DvripPacket>) {
      return Failure<NvrSystemInfo>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    final Object? sys = json?['SystemInfo'];
    if (sys is Map<String, dynamic>) {
      return Success<NvrSystemInfo>(NvrSystemInfo.fromJson(sys));
    }
    return const Success<NvrSystemInfo>(NvrSystemInfo());
  }

  /// Consulta configuração de codificação do canal (`NetUse.DigitalEncode.[ch]` ou `Simplify.Encode.[ch]`).
  Future<Result<NvrChannelEncodeConfig>> fetchChannelEncodeConfig(
    int channel,
  ) async {
    final List<String> candidateKeys = <String>[
      'NetUse.DigitalEncode.[$channel]',
      'Simplify.Encode.[$channel]',
      'Simplify.Encode',
    ];

    Map<String, dynamic>? foundPayload;
    String matchedKey = candidateKeys.first;

    for (final String key in candidateKeys) {
      final Result<DvripPacket> resp = await sendAndWait(
        messageId: 1042,
        expectedResponseIds: const <int>{1043},
        body: <String, dynamic>{'Name': key, 'SessionID': sessionHex},
      );
      if (resp is Success<DvripPacket>) {
        final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
          resp.value.payload,
        );
        if (json?['Ret'] == 100) {
          final Object? data = json?[key];
          if (data is List && data.isNotEmpty && data.first is Map) {
            foundPayload = (data.first as Map).cast<String, dynamic>();
            matchedKey = key;
            break;
          } else if (data is Map) {
            foundPayload = data.cast<String, dynamic>();
            matchedKey = key;
            break;
          }
        }
      }
    }

    if (foundPayload == null) {
      return Failure<NvrChannelEncodeConfig>(
        'Não foi possível obter configuração de codificação do Canal ${channel + 1}.',
      );
    }

    _channelEncodeConfigKey[channel] = matchedKey;
    _rawConfigs[matchedKey] = foundPayload;

    // Consulta também estado do SmartH264
    bool isSmartH264 = true;
    final Result<DvripPacket> smartResp = await sendAndWait(
      messageId: 1042,
      expectedResponseIds: const <int>{1043},
      body: <String, dynamic>{
        'Name': 'AVEnc.SmartH264.[$channel]',
        'SessionID': sessionHex,
      },
    );
    if (smartResp is Success<DvripPacket>) {
      final Map<String, dynamic>? smartJson = DvripCryptoUtils.tryParseJsonMap(
        smartResp.value.payload,
      );
      final Object? smartObj = smartJson?['AVEnc.SmartH264.[$channel]'];
      if (smartObj is Map && smartObj['SmartH264'] is bool) {
        isSmartH264 = smartObj['SmartH264'] as bool;
      }
    }

    return Success<NvrChannelEncodeConfig>(
      NvrChannelEncodeConfig.fromJson(
        channel: channel,
        json: foundPayload,
        smartH264: isSmartH264,
      ),
    );
  }

  /// Salva parâmetros de codificação de um canal (`msg_id = 1040 -> 1041`).
  Future<Result<void>> saveChannelEncodeConfig(
    int channel,
    NvrChannelEncodeConfig config,
  ) async {
    final String key =
        _channelEncodeConfigKey[channel] ?? 'NetUse.DigitalEncode.[$channel]';
    final Map<String, dynamic> raw = _rawConfigs[key] ?? <String, dynamic>{};
    final Map<String, dynamic> updatedFormat = config.toJson();

    final Map<String, dynamic> merged = Map<String, dynamic>.from(raw);
    merged['MainFormat'] = updatedFormat['MainFormat'];
    merged['ExtraFormat'] = updatedFormat['ExtraFormat'];

    final Object payloadToSend = key.startsWith('NetUse.DigitalEncode')
        ? <Map<String, dynamic>>[merged]
        : merged;

    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': key,
        'SessionID': sessionHex,
        key: payloadToSend,
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<void>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (!isAcceptableCommandRet(json?['Ret'])) {
      return Failure<void>(
        'O NVR rejeitou a configuração de codificação (Ret=${json?['Ret']}).',
      );
    }

    // Salva SmartH264
    await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': 'AVEnc.SmartH264.[$channel]',
        'SessionID': sessionHex,
        'AVEnc.SmartH264.[$channel]': <String, dynamic>{
          'SmartH264': config.smartH264,
        },
      },
    );

    _rawConfigs[key] = merged;
    return const Success<void>(null);
  }

  /// Garante que `AudioEnable: true` esteja habilitado nos fluxos `MainFormat` e `ExtraFormat`
  /// do canal informado para que o NVR envie os quadros `0xFA` G.711A no `OPMonitor`.
  Future<Result<bool>> ensureChannelAudioEnabled(int channel) async {
    try {
      final Result<NvrChannelEncodeConfig> cfgRes =
          await fetchChannelEncodeConfig(channel);
      if (cfgRes is Failure<NvrChannelEncodeConfig>) {
        return Failure<bool>(cfgRes.message, cfgRes.cause);
      }
      final NvrChannelEncodeConfig cfg = cfgRes.dataOrNull!;
      if (cfg.mainFormat.audioEnable && cfg.extraFormat.audioEnable) {
        return const Success<bool>(false);
      }
      final NvrChannelEncodeConfig updated = cfg.copyWith(
        mainFormat: cfg.mainFormat.copyWith(audioEnable: true),
        extraFormat: cfg.extraFormat.copyWith(audioEnable: true),
      );
      final Result<void> saveRes = await saveChannelEncodeConfig(
        channel,
        updated,
      );
      if (saveRes is Failure<void>) {
        return Failure<bool>(saveRes.message, saveRes.cause);
      }
      return const Success<bool>(true);
    } catch (e) {
      return Failure<bool>(
        'Erro ao habilitar áudio do canal ${channel + 1}: $e',
        e,
      );
    }
  }

  /// Consulta configuração de detecção de movimento (`Detect.MotionDetect.[ch]`).
  Future<Result<NvrMotionDetectConfig>> fetchMotionDetectConfig(
    int channel,
  ) async {
    final String key = 'Detect.MotionDetect.[$channel]';
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1042,
      expectedResponseIds: const <int>{1043},
      body: <String, dynamic>{'Name': key, 'SessionID': sessionHex},
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<NvrMotionDetectConfig>(resp.message, resp.cause);
    }

    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (json?['Ret'] != 100) {
      return Failure<NvrMotionDetectConfig>(
        'Falha ao obter MotionDetect (Ret=${json?['Ret']}).',
      );
    }

    final Object? payload = json?[key];
    if (payload is! Map<String, dynamic>) {
      return Failure<NvrMotionDetectConfig>('Payload inválido para $key.');
    }

    _rawConfigs[key] = payload;
    return Success<NvrMotionDetectConfig>(
      NvrMotionDetectConfig.fromJson(channel: channel, json: payload),
    );
  }

  /// Salva parâmetros de detecção de movimento (`msg_id = 1040 -> 1041`).
  Future<Result<void>> saveMotionDetectConfig(
    int channel,
    NvrMotionDetectConfig config,
  ) async {
    final String key = 'Detect.MotionDetect.[$channel]';
    final Map<String, dynamic> raw = _rawConfigs[key] ?? <String, dynamic>{};
    final Map<String, dynamic> handler =
        raw['EventHandler'] is Map<String, dynamic>
        ? (raw['EventHandler'] as Map<String, dynamic>)
        : <String, dynamic>{};

    final Map<String, dynamic> updated = config.toJson(handler);
    if (raw['Region'] != null) {
      updated['Region'] = raw['Region'];
    }

    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': key,
        'SessionID': sessionHex,
        key: updated,
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<void>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (!isAcceptableCommandRet(json?['Ret'])) {
      return Failure<void>(
        'NVR recusou salvar MotionDetect (Ret=${json?['Ret']}).',
      );
    }

    _rawConfigs[key] = updated;
    return const Success<void>(null);
  }

  /// Consulta parâmetros de gravação no HD do canal (`Record.[ch]`).
  Future<Result<NvrRecordConfig>> fetchRecordConfig(int channel) async {
    final String key = 'Record.[$channel]';
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1042,
      expectedResponseIds: const <int>{1043},
      body: <String, dynamic>{'Name': key, 'SessionID': sessionHex},
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<NvrRecordConfig>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (json?['Ret'] != 100) {
      return Failure<NvrRecordConfig>(
        'Falha ao obter Record (Ret=${json?['Ret']}).',
      );
    }

    final Object? payload = json?[key];
    if (payload is! Map<String, dynamic>) {
      return Failure<NvrRecordConfig>('Payload inválido para $key.');
    }

    _rawConfigs[key] = payload;
    return Success<NvrRecordConfig>(
      NvrRecordConfig.fromJson(channel: channel, json: payload),
    );
  }

  /// Salva parâmetros de gravação no HD do canal (`msg_id = 1040 -> 1041`).
  Future<Result<void>> saveRecordConfig(
    int channel,
    NvrRecordConfig config,
  ) async {
    final String key = 'Record.[$channel]';
    final Map<String, dynamic> raw = _rawConfigs[key] ?? <String, dynamic>{};
    final Map<String, dynamic> updated = config.toJson(raw);

    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': key,
        'SessionID': sessionHex,
        key: updated,
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<void>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (!isAcceptableCommandRet(json?['Ret'])) {
      return Failure<void>('NVR recusou salvar Record (Ret=${json?['Ret']}).');
    }

    _rawConfigs[key] = updated;
    return const Success<void>(null);
  }

  /// Consulta discos e capacidade de armazenamento (`StorageInfo`, `msg_id = 1020 -> 1021`).
  Future<Result<NvrStorageInfo>> fetchStorageInfo() async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1020,
      expectedResponseIds: const <int>{1021},
      body: <String, dynamic>{'Name': 'StorageInfo', 'SessionID': sessionHex},
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<NvrStorageInfo>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (json?['Ret'] != 100) {
      return Failure<NvrStorageInfo>(
        'Falha ao obter StorageInfo (Ret=${json?['Ret']}).',
      );
    }

    final Object? rawList = json?['StorageInfo'];
    if (rawList is! List) {
      return const Success<NvrStorageInfo>(
        NvrStorageInfo(disks: <NvrPhysicalDisk>[]),
      );
    }

    return Success<NvrStorageInfo>(NvrStorageInfo.fromJson(rawList));
  }

  /// Formata uma partição / disco do gravador (`OPStorageManager`, `msg_id = 1450 -> 1451`).
  Future<Result<void>> formatStoragePartition({
    required int serialNo,
    required int partNo,
  }) async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1450,
      expectedResponseIds: const <int>{1451},
      body: <String, dynamic>{
        'Name': 'OPStorageManager',
        'SessionID': sessionHex,
        'OPStorageManager': <String, dynamic>{
          'Action': 'ClearPartition',
          'PartNo': partNo,
          'SerialNo': serialNo,
          'Type': 'Data',
        },
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<void>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (json?['Ret'] != 100) {
      return Failure<void>(
        'NVR recusou formatar o disco (Ret=${json?['Ret']}).',
      );
    }
    return const Success<void>(null);
  }

  /// Consulta configurações de rede (`NetWork.NetCommon`, `msg_id = 1042 -> 1043`).
  Future<Result<NvrNetworkConfig>> fetchNetworkConfig() async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1042,
      expectedResponseIds: const <int>{1043},
      body: <String, dynamic>{
        'Name': 'NetWork.NetCommon',
        'SessionID': sessionHex,
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<NvrNetworkConfig>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (json?['Ret'] != 100) {
      return Failure<NvrNetworkConfig>(
        'Falha ao obter rede (Ret=${json?['Ret']}).',
      );
    }

    final Object? data = json?['NetWork.NetCommon'];
    if (data is! Map<String, dynamic>) {
      return const Failure<NvrNetworkConfig>('Dados de rede ausentes.');
    }

    _rawConfigs['NetWork.NetCommon'] = data;
    return Success<NvrNetworkConfig>(NvrNetworkConfig.fromJson(data));
  }

  /// Salva parâmetros de rede IP do gravador (`msg_id = 1040 -> 1041`).
  Future<Result<void>> saveNetworkConfig(NvrNetworkConfig config) async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': 'NetWork.NetCommon',
        'SessionID': sessionHex,
        'NetWork.NetCommon': config.toJson(),
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<void>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (!isAcceptableCommandRet(json?['Ret'])) {
      return Failure<void>('NVR recusou salvar rede (Ret=${json?['Ret']}).');
    }
    return const Success<void>(null);
  }

  /// Consulta horário do relógio do NVR (`OPTimeQuery`, `msg_id = 1452 -> 1453`).
  Future<Result<String>> fetchDeviceTime() async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1452,
      expectedResponseIds: const <int>{1453},
      body: <String, dynamic>{'Name': 'OPTimeQuery', 'SessionID': sessionHex},
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<String>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    final String timeStr =
        (json?['OPTimeQuery'] ?? json?['OPTimeSetting'])?.toString().trim() ??
        '';
    if (timeStr.isNotEmpty) {
      return Success<String>(timeStr);
    }
    return const Failure<String>('Horário não retornado pelo NVR.');
  }

  /// Sincroniza o relógio do NVR com o horário local fornecido ou atual (`OPTimeSetting`, `msg_id = 1450 -> 1451`).
  Future<Result<void>> syncDeviceTime([DateTime? targetTime]) async {
    final DateTime dt = targetTime ?? DateTime.now();
    final String timeStr =
        '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';

    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1450,
      expectedResponseIds: const <int>{1451},
      body: <String, dynamic>{
        'Name': 'OPTimeSetting',
        'SessionID': sessionHex,
        'OPTimeSetting': timeStr,
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<void>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (!isAcceptableCommandRet(json?['Ret'])) {
      return Failure<void>(
        'NVR recusou ajuste de horário (Ret=${json?['Ret']}).',
      );
    }
    return const Success<void>(null);
  }

  /// Consulta configurações gerais e de localização (`General.General` e `General.Location`).
  Future<Result<NvrGeneralConfig>> fetchGeneralConfig() async {
    Map<String, dynamic> general = <String, dynamic>{};
    Map<String, dynamic> location = <String, dynamic>{};

    final Result<DvripPacket> gResp = await sendAndWait(
      messageId: 1042,
      expectedResponseIds: const <int>{1043},
      body: <String, dynamic>{
        'Name': 'General.General',
        'SessionID': sessionHex,
      },
    );
    if (gResp is Success<DvripPacket>) {
      final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
        gResp.value.payload,
      );
      if (json?['General.General'] is Map<String, dynamic>) {
        general = json!['General.General'] as Map<String, dynamic>;
      }
    }

    final Result<DvripPacket> lResp = await sendAndWait(
      messageId: 1042,
      expectedResponseIds: const <int>{1043},
      body: <String, dynamic>{
        'Name': 'General.Location',
        'SessionID': sessionHex,
      },
    );
    if (lResp is Success<DvripPacket>) {
      final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
        lResp.value.payload,
      );
      if (json?['General.Location'] is Map<String, dynamic>) {
        location = json!['General.Location'] as Map<String, dynamic>;
      }
    }

    _rawConfigs['General.General'] = general;
    _rawConfigs['General.Location'] = location;
    return Success<NvrGeneralConfig>(
      NvrGeneralConfig.fromJson(general: general, location: location),
    );
  }

  /// Salva parâmetros gerais (`General.General` e `General.Location`).
  Future<Result<void>> saveGeneralConfig(NvrGeneralConfig config) async {
    final Map<String, dynamic> general = Map<String, dynamic>.from(
      _rawConfigs['General.General'] ?? <String, dynamic>{},
    );
    general['MachineName'] = config.machineName;
    general['OverWrite'] = config.overwrite;
    general['AutoLogout'] = config.autoLogoutMinutes;

    final Map<String, dynamic> location = Map<String, dynamic>.from(
      _rawConfigs['General.Location'] ?? <String, dynamic>{},
    );
    location['VideoFormat'] = config.videoFormat;
    location['DateFormat'] = config.dateFormat;
    location['DateSeparator'] = config.dateSeparator;

    await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': 'General.General',
        'SessionID': sessionHex,
        'General.General': general,
      },
    );

    await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': 'General.Location',
        'SessionID': sessionHex,
        'General.Location': location,
      },
    );

    _rawConfigs['General.General'] = general;
    _rawConfigs['General.Location'] = location;
    return const Success<void>(null);
  }

  /// Salva títulos de canais no gravador (`ChannelTitle`, `msg_id = 1040 -> 1041`).
  Future<Result<void>> saveChannelTitles(List<String> titles) async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: 1040,
      expectedResponseIds: const <int>{1041},
      body: <String, dynamic>{
        'Name': 'ChannelTitle',
        'SessionID': sessionHex,
        'ChannelTitle': titles,
      },
    );

    if (resp is Failure<DvripPacket>) {
      return Failure<void>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (!isAcceptableCommandRet(json?['Ret'])) {
      return Failure<void>(
        'NVR recusou salvar títulos dos canais (Ret=${json?['Ret']}).',
      );
    }
    return const Success<void>(null);
  }

  /// Envia comando de reinicialização remota do hardware (`OPMachine`, `Action: Reboot`).
  Future<Result<void>> rebootDevice() async {
    try {
      await sendJson(
        messageId: 1450,
        body: <String, dynamic>{
          'Name': 'OPMachine',
          'SessionID': sessionHex,
          'OPMachine': <String, dynamic>{'Action': 'Reboot'},
        },
      );
      return const Success<void>(null);
    } catch (e) {
      return Failure<void>('Erro ao enviar reboot ao NVR: $e', e);
    }
  }

  /// Envia comando de restauração dos padrões de fábrica (`OPDefaultConfig`).
  Future<Result<void>> restoreFactoryDefaults() async {
    try {
      await sendJson(
        messageId: 1450,
        body: <String, dynamic>{
          'Name': 'OPDefaultConfig',
          'SessionID': sessionHex,
          'OPDefaultConfig': <String, dynamic>{},
        },
      );
      return const Success<void>(null);
    } catch (e) {
      return Failure<void>('Erro ao enviar restore factory ao NVR: $e', e);
    }
  }

  Future<void> _commandQueue = Future<void>.value();

  /// Fila sequencial (FIFO) para garantir que comandos enviados pelo socket TCP
  /// não sofram sobreposição de pacotes nem concorrência de escuta.
  Future<T> _enqueueCommand<T>(Future<T> Function() task) {
    final Completer<T> completer = Completer<T>();
    _commandQueue = _commandQueue.catchError((_) {}).then((_) async {
      try {
        final T res = await task();
        completer.complete(res);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Envia um comando JSON e aguarda o pacote de resposta esperado de forma serializada.
  Future<Result<DvripPacket>> sendAndWait({
    required int messageId,
    required Set<int> expectedResponseIds,
    required Map<String, dynamic> body,
  }) {
    return _enqueueCommand(
      () => _executeSendAndWait(
        messageId: messageId,
        expectedResponseIds: expectedResponseIds,
        body: body,
      ),
    );
  }

  Future<Result<DvripPacket>> _executeSendAndWait({
    required int messageId,
    required Set<int> expectedResponseIds,
    required Map<String, dynamic> body,
  }) async {
    final Socket? sock = _socket;
    if (!_isConnected || sock == null) {
      return const Failure<DvripPacket>('Socket DVRIP não está conectado.');
    }

    try {
      final Completer<DvripPacket> completer = Completer<DvripPacket>();
      final BytesBuilder multiPacketPayload = BytesBuilder(copy: false);

      late final StreamSubscription<DvripPacket> sub;
      sub = _packetController.stream.listen((DvripPacket pkt) {
        if (expectedResponseIds.contains(pkt.messageId)) {
          multiPacketPayload.add(pkt.payload);
          final bool isMultipart = pkt.totalPackets > 1;
          final bool isLast =
              !isMultipart || (pkt.currentPacket + 1 >= pkt.totalPackets);
          if (isLast && !completer.isCompleted) {
            completer.complete(
              DvripPacket(
                version: pkt.version,
                sessionId: pkt.sessionId,
                sequence: pkt.sequence,
                totalPackets: pkt.totalPackets,
                currentPacket: pkt.currentPacket,
                messageId: pkt.messageId,
                payload: multiPacketPayload.takeBytes(),
              ),
            );
          }
        }
      });

      try {
        await sendJson(messageId: messageId, body: body);
        final DvripPacket result = await completer.future.timeout(timeout);
        return Success<DvripPacket>(result);
      } finally {
        await sub.cancel();
      }
    } on TimeoutException catch (e) {
      return Failure<DvripPacket>(
        'Tempo esgotado aguardando resposta do comando $messageId em $host:$port.',
        e,
      );
    } catch (e) {
      return Failure<DvripPacket>(
        'Erro de comunicação no comando $messageId: $e',
        e,
      );
    }
  }

  /// Envia um comando JSON genérico no formato `{Name, SessionID, <Name>: data}`
  /// e devolve o corpo da resposta quando o `Ret` é aceitável (100/205).
  ///
  /// Centraliza o envio, o parse e a validação do código de retorno para que os
  /// serviços especializados (usuários, câmeras remotas…) não repitam esse fluxo.
  Future<Result<Map<String, dynamic>>> requestJson({
    required int messageId,
    required String name,
    Object? data,
    Set<int>? responseIds,
  }) {
    return requestRawJson(
      messageId: messageId,
      body: <String, dynamic>{'Name': name, name: ?data},
      responseIds: responseIds,
    );
  }

  /// Variante de [requestJson] para comandos de corpo plano (ex.: `ModifyUser`,
  /// `DelUser`, `ModifyPassword`), cujo JSON não segue o envelope
  /// `{Name, <Name>: data}`. O `SessionID` é incluído automaticamente.
  Future<Result<Map<String, dynamic>>> requestRawJson({
    required int messageId,
    required Map<String, dynamic> body,
    Set<int>? responseIds,
  }) async {
    final Result<DvripPacket> resp = await sendAndWait(
      messageId: messageId,
      expectedResponseIds: responseIds ?? <int>{messageId + 1},
      body: <String, dynamic>{...body, 'SessionID': sessionHex},
    );
    if (resp is Failure<DvripPacket>) {
      return Failure<Map<String, dynamic>>(resp.message, resp.cause);
    }
    final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
      resp.dataOrNull!.payload,
    );
    if (json == null) {
      return Failure<Map<String, dynamic>>(
        'Resposta inválida do dispositivo ao comando $messageId.',
      );
    }
    if (!isAcceptableCommandRet(json['Ret'])) {
      return Failure<Map<String, dynamic>>(describeCommandRet(json['Ret']));
    }
    return Success<Map<String, dynamic>>(json);
  }

  /// Traduz códigos `Ret` comuns do protocolo DVRIP em mensagens amigáveis.
  static String describeCommandRet(Object? ret) {
    final int? code = _parseHexInt(ret);
    return switch (code) {
      103 => 'Operação não permitida pelo dispositivo (Ret=103).',
      104 => 'Este usuário está conectado ao dispositivo agora. Aguarde alguns segundos e tente novamente (Ret=104).',
      105 => 'Sessão expirada. Reconecte ao dispositivo (Ret=105).',
      106 => 'Usuário ou senha incorretos (Ret=106).',
      107 =>
        'O usuário conectado não tem permissão para esta operação (Ret=107).',
      203 => 'Senha atual incorreta (Ret=203).',
      null => 'O dispositivo não retornou um código de resposta válido.',
      _ => 'O dispositivo recusou a operação (Ret=$code).',
    };
  }

  /// Envia um pacote JSON sem aguardar resposta.
  Future<void> sendJson({
    required int messageId,
    required Map<String, dynamic> body,
  }) async {
    final Socket? sock = _socket;
    if (sock == null || !_isConnected) {
      throw const SocketException('Socket fechado');
    }
    final int seq = _sequence++;
    final DvripPacket packet = DvripPacket.fromJson(
      sessionId: _sessionId,
      sequence: seq,
      messageId: messageId,
      body: body,
    );
    sock.add(packet.toBytes());
    await sock.flush();
  }

  /// Consulta em `ChannelSystemFunction` (`msg_id = 1362 -> 1363`) quais canais suportam
  /// intercomunicação bidirecional direta com a câmera IPC (`SupportIPCTalk`).
  Future<Result<Map<int, bool>>> fetchChannelIpcTalkSupport() async {
    try {
      final Result<DvripPacket> resp = await sendAndWait(
        messageId: 1362,
        expectedResponseIds: const <int>{1362, 1363},
        body: <String, dynamic>{
          'Name': 'ChannelSystemFunction',
          'SessionID': sessionHex,
        },
      );
      if (resp is Failure<DvripPacket>) {
        return Failure<Map<int, bool>>(resp.message, resp.cause);
      }
      final Map<String, dynamic>? json = DvripCryptoUtils.tryParseJsonMap(
        resp.dataOrNull!.payload,
      );
      final Object? fnObj = json?['ChannelSystemFunction'];
      if (fnObj is! Map<String, dynamic>) {
        return const Success<Map<int, bool>>(<int, bool>{});
      }
      final Object? rawList = fnObj['SupportIPCTalk'];
      if (rawList is! List) {
        return const Success<Map<int, bool>>(<int, bool>{});
      }
      final Map<int, bool> result = <int, bool>{};
      for (int i = 0; i < rawList.length; i++) {
        final Object? val = rawList[i];
        result[i] = val == 1 || val == true || val == '1';
      }
      return Success<Map<int, bool>>(result);
    } catch (e) {
      return Failure<Map<int, bool>>(
        'Falha ao consultar SupportIPCTalk: $e',
        e,
      );
    }
  }

  /// Envia um pacote binário bruto (ex: `msg_id = 1432` `OPTalk` Audio Data) sem aguardar resposta.
  Future<void> sendBinary({
    required int messageId,
    required Uint8List payload,
    int version = 0,
    int? sequenceOverride,
    int totalPackets = 0,
    int currentPacket = 0,
  }) async {
    final Socket? sock = _socket;
    if (sock == null || !_isConnected) {
      throw const SocketException('Socket fechado');
    }
    final int seq = sequenceOverride ?? _sequence++;
    final DvripPacket packet = DvripPacket(
      version: version,
      sessionId: _sessionId,
      sequence: seq,
      totalPackets: totalPackets,
      currentPacket: currentPacket,
      messageId: messageId,
      payload: payload,
    );
    sock.add(packet.toBytes());
    await sock.flush();
  }

  /// Verifica se o código `Ret` do NVR indica sucesso (`100`) ou transição benigna (`205`).
  /// Conforme especificação do protocolo DVRIP (Seção 2.2), `Ret = 205` em comandos pós-login
  /// não deve lançar falha fatal nem encerrar a sessão. Suporta int, string decimal e hex.
  static bool isAcceptableCommandRet(Object? ret) {
    if (ret is int) {
      return ret == 100 || ret == 205;
    }
    if (ret is String) {
      final String trimmed = ret.trim().toLowerCase();
      final int? parsed = trimmed.startsWith('0x')
          ? int.tryParse(trimmed.substring(2), radix: 16)
          : int.tryParse(trimmed);
      return parsed == 100 || parsed == 205;
    }
    return false;
  }

  void _startKeepAliveTimer() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = Timer.periodic(keepAliveInterval, (_) async {
      if (!_isConnected || _socket == null) {
        return;
      }
      try {
        await sendJson(
          messageId: 1006,
          body: <String, dynamic>{'Name': 'KeepAlive', 'SessionID': sessionHex},
        );
      } catch (_) {}
    });
  }

  static int? _parseHexInt(Object? raw) {
    if (raw is int) {
      return raw;
    }
    if (raw is String) {
      final String trimmed = raw.trim();
      if (trimmed.toLowerCase().startsWith('0x')) {
        return int.tryParse(trimmed.substring(2), radix: 16);
      }
      return int.tryParse(trimmed) ?? int.tryParse(trimmed, radix: 16);
    }
    return null;
  }

  static DateTime? _tryParseDvrDate(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) {
      return null;
    }
    final String iso = raw.trim().replaceFirst(' ', 'T');
    return DateTime.tryParse(iso);
  }

  void _handleDisconnect() {
    _isConnected = false;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
  }

  Future<void> close() async {
    _handleDisconnect();
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    if (!_packetController.isClosed) {
      await _packetController.close();
    }
  }
}
