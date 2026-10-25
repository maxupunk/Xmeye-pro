import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/result.dart';
import '../../core/utils/sofia_md5.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';
import '../protocol/dvrip_packet.dart';

/// Cliente TCP nativo para o protocolo Xiongmai DVRIP / NetSurveillance (porta padrão 34567).
class DvripClient {
  final String host;
  final int port;
  final Duration timeout;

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
  });

  int get sessionId => _sessionId;
  bool get isConnected => _isConnected;
  Stream<DvripPacket> get packetStream => _packetController.stream;

  String get sessionHex =>
      '0x${_sessionId.toRadixString(16).padLeft(8, '0')}';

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
      final Map<String, dynamic>? json =
          DvripCryptoUtils.tryParseJsonMap(loginResp.dataOrNull!.payload);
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

      final Map<String, dynamic>? json =
          DvripCryptoUtils.tryParseJsonMap(loginResp.dataOrNull!.payload);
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
      int channelNum =
          json['ChannelNum'] is int ? json['ChannelNum'] as int : 0;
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
        body: <String, dynamic>{
          'Name': 'SystemInfo',
          'SessionID': sessionHex,
        },
      );
      if (sysResp is Success<DvripPacket>) {
        final Map<String, dynamic>? sysJson =
            DvripCryptoUtils.tryParseJsonMap(sysResp.value.payload);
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
      final List<ChannelEntity> channels =
          await _fetchChannelTitles(effectiveFallback);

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
      204 => 'Usuário não existe no NVR (Ret=204). Verifique o nome de usuário.',
      205 => 'Senha incorreta ou usuário inválido (Ret=205). Verifique as credenciais.',
      206 => 'Conta temporariamente bloqueada no NVR por tentativas inválidas (Ret=206).',
      _ => 'Autenticação recusada pelo NVR (código Ret=$ret). Verifique usuário e senha.',
    };
  }

  Future<List<ChannelEntity>> _fetchChannelTitles(int fallbackCount) async {
    final Result<DvripPacket> titleResp = await sendAndWait(
      messageId: 1048,
      expectedResponseIds: const <int>{1049},
      body: <String, dynamic>{
        'Name': 'ChannelTitle',
        'SessionID': sessionHex,
      },
    );

    if (titleResp is Success<DvripPacket>) {
      final Map<String, dynamic>? json =
          DvripCryptoUtils.tryParseJsonMap(titleResp.value.payload);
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

  /// Envia comando de controle PTZ (`msg_id = 1400`).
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
    try {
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
            'Pattern': stop ? 'SetEnd' : 'SetBegin',
            'Preset': stop ? 65535 : preset,
            'Step': stop ? 0 : step.clamp(1, 8),
            'Tile': 0,
          },
        },
      };
      await sendJson(messageId: 1400, body: body);
      return const Success<void>(null);
    } catch (e) {
      return Failure<void>('Erro ao enviar comando PTZ: $e', e);
    }
  }

  /// Busca arquivos de gravação no HD do NVR (`OPFileQuery`, `msg_id = 1440 -> 1441`).
  Future<Result<List<RecordingSegment>>> queryRecordings({
    required int channel,
    required DateTime date,
  }) async {
    if (!_isConnected || _socket == null) {
      return const Failure<List<RecordingSegment>>('Sessão DVRIP desconectada.');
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

    final Map<String, dynamic>? json =
        DvripCryptoUtils.tryParseJsonMap(resp.dataOrNull!.payload);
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
        final String fileName =
            item['FileName'] is String ? item['FileName'] as String : '';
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

  /// Envia um comando JSON e aguarda o pacote de resposta esperado.
  Future<Result<DvripPacket>> sendAndWait({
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

  void _startKeepAliveTimer() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = Timer.periodic(const Duration(seconds: 12), (_) async {
      if (!_isConnected || _socket == null) {
        return;
      }
      try {
        await sendJson(
          messageId: 1006,
          body: <String, dynamic>{
            'Name': 'KeepAlive',
            'SessionID': sessionHex,
          },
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
