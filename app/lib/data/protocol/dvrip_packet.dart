import 'dart:convert';
import 'dart:typed_data';

/// Representa um pacote binário completo do protocolo Xiongmai DVRIP (Header 20B + Payload).
class DvripPacket {
  static const int headerSize = 20;
  static const int magicByte = 0xFF;

  final int version;
  final int sessionId;
  final int sequence;
  final int totalPackets;
  final int currentPacket;
  final int messageId;
  final Uint8List payload;

  const DvripPacket({
    this.version = 0,
    required this.sessionId,
    required this.sequence,
    this.totalPackets = 0,
    this.currentPacket = 0,
    required this.messageId,
    required this.payload,
  });

  /// Serializa um pacote DVRIP com payload binário em `Uint8List` (20B header little-endian + body).
  Uint8List toBytes() {
    final int bodyLen = payload.length;
    final Uint8List buffer = Uint8List(headerSize + bodyLen);
    final ByteData view = ByteData.sublistView(buffer);

    view.setUint8(0, magicByte);
    view.setUint8(1, version & 0xFF);
    view.setUint8(2, 0);
    view.setUint8(3, 0);
    view.setUint32(4, sessionId, Endian.little);
    view.setUint32(8, sequence, Endian.little);
    view.setUint8(12, totalPackets & 0xFF);
    view.setUint8(13, currentPacket & 0xFF);
    view.setUint16(14, messageId & 0xFFFF, Endian.little);
    view.setUint32(16, bodyLen, Endian.little);

    if (bodyLen > 0) {
      buffer.setRange(headerSize, headerSize + bodyLen, payload);
    }
    return buffer;
  }

  /// Cria um pacote DVRIP a partir de um Mapa JSON, adicionando o terminador `\n\x00`.
  factory DvripPacket.fromJson({
    required int sessionId,
    required int sequence,
    required int messageId,
    required Map<String, dynamic> body,
    int version = 0,
  }) {
    final String jsonStr = jsonEncode(body);
    final List<int> utf8Bytes = utf8.encode(jsonStr);
    final Uint8List payload = Uint8List(utf8Bytes.length + 2);
    payload.setRange(0, utf8Bytes.length, utf8Bytes);
    payload[utf8Bytes.length] = 0x0A; // '\n'
    payload[utf8Bytes.length + 1] = 0x00; // '\0'

    return DvripPacket(
      version: version,
      sessionId: sessionId,
      sequence: sequence,
      messageId: messageId,
      payload: payload,
    );
  }
}

/// Acumulador de stream TCP que reconstrói pacotes `DvripPacket` completos
/// mesmo quando fragmentados em múltiplos segmentos TCP.
///
/// Otimizado com fast-path $O(1)$ para evitar cópias de memória intermediárias
/// (`takeBytes`) enquanto um pacote de mídia grande ainda está incompleto.
class DvripStreamFramer {
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  int _expectedTotalSize = 0;

  /// Adiciona novos bytes recebidos do socket e retorna todos os pacotes completos disponíveis.
  List<DvripPacket> addChunk(Uint8List chunk) {
    if (chunk.isEmpty) {
      return const <DvripPacket>[];
    }
    _buffer.add(chunk);

    // Fast-path O(1): se já conhecemos o tamanho do pacote atual e ainda não chegaram
    // bytes suficientes no buffer TCP, evitamos achatar/copiar o BytesBuilder.
    if (_expectedTotalSize > 0 && _buffer.length < _expectedTotalSize) {
      return const <DvripPacket>[];
    }
    if (_buffer.length < DvripPacket.headerSize) {
      return const <DvripPacket>[];
    }

    final Uint8List current = _buffer.takeBytes();
    int offset = 0;
    _expectedTotalSize = 0;
    final List<DvripPacket> packets = <DvripPacket>[];

    while (current.length - offset >= DvripPacket.headerSize) {
      // Sincroniza no magic byte 0xFF caso haja ruído
      if (current[offset] != DvripPacket.magicByte) {
        final int nextMagic = current.indexOf(DvripPacket.magicByte, offset + 1);
        if (nextMagic == -1) {
          offset = current.length;
          break;
        }
        offset = nextMagic;
        if (current.length - offset < DvripPacket.headerSize) {
          break;
        }
      }

      final ByteData headerView = ByteData.sublistView(
        current,
        offset,
        offset + DvripPacket.headerSize,
      );
      final int version = headerView.getUint8(1);
      final int sessionId = headerView.getUint32(4, Endian.little);
      final int sequence = headerView.getUint32(8, Endian.little);
      final int totalPackets = headerView.getUint8(12);
      final int currentPacket = headerView.getUint8(13);
      final int messageId = headerView.getUint16(14, Endian.little);
      final int bodyLength = headerView.getUint32(16, Endian.little);

      // Proteção defensiva contra tamanhos inválidos (> 16 MB)
      if (bodyLength < 0 || bodyLength > 16 * 1024 * 1024) {
        offset += 1;
        continue;
      }

      final int totalPacketSize = DvripPacket.headerSize + bodyLength;
      if (current.length - offset < totalPacketSize) {
        // Registra o tamanho total esperado para evitar flatten nas próximas leituras TCP
        _expectedTotalSize = totalPacketSize;
        break;
      }

      final Uint8List payload = Uint8List.fromList(
        Uint8List.sublistView(
          current,
          offset + DvripPacket.headerSize,
          offset + totalPacketSize,
        ),
      );

      packets.add(
        DvripPacket(
          version: version,
          sessionId: sessionId,
          sequence: sequence,
          totalPackets: totalPackets,
          currentPacket: currentPacket,
          messageId: messageId,
          payload: payload,
        ),
      );
      offset += totalPacketSize;
    }

    if (offset < current.length) {
      _buffer.add(Uint8List.sublistView(current, offset));
    }
    return packets;
  }

  void clear() {
    _buffer.clear();
    _expectedTotalSize = 0;
  }
}

