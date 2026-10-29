import 'dart:typed_data';

/// Muxer MPEG-TS (Transport Stream - ISO/IEC 13818-1) ultraleve de baixíssima latência em puro Dart.
/// Empacota quadros brutos de vídeo H.264 (tipo 0x1B) e H.265/HEVC (tipo 0x24)
/// em pacotes padronizados de 188 bytes compatíveis com o demuxer nativo `mpegts` do libmpv/FFmpeg.
///
/// Otimizado com alocação contígua única por quadro (`setRange` nativo) e tabelas
/// PAT/PMT pré-calculadas para suportar 4, 9 ou 16 câmeras simultâneas com mínimo uso de CPU.
class MpegTsMuxer {
  final bool isHevc;
  int _patCc = 0;
  int _pmtCc = 0;
  int _videoCc = 0;
  int _pts90khz = 90000; // Inicia em 1 segundo (clock de 90 kHz)

  static final Uint8List _cachedPatPayload = _buildPatPayload();
  static final Uint8List _cachedPmtH264Payload = _buildPmtPayload(isHevc: false);
  static final Uint8List _cachedPmtHevcPayload = _buildPmtPayload(isHevc: true);

  MpegTsMuxer({this.isHevc = false});

  static Uint8List _buildPatPayload() {
    final Uint8List section = Uint8List(16);
    final ByteData view = ByteData.sublistView(section);
    section[0] = 0x00; // table_id = PAT
    view.setUint16(1, 0xB00D); // section_syntax_indicator=1, len=13 (0x0D)
    view.setUint16(3, 0x0001); // transport_stream_id = 1
    section[5] = 0xC1; // version=0, current_next_indicator=1
    section[6] = 0x00; // section_number = 0
    section[7] = 0x00; // last_section_number = 0
    view.setUint16(8, 0x0001); // program_number = 1
    view.setUint16(10, 0xF000 | 0x1000); // PMT PID = 0x1000
    final int crc = _calculateCrc32(section, 0, 12);
    view.setUint32(12, crc);

    final Uint8List payload = Uint8List(17);
    payload[0] = 0x00; // pointer field
    payload.setRange(1, 17, section);
    return payload;
  }

  static Uint8List _buildPmtPayload({required bool isHevc}) {
    final int streamType = isHevc ? 0x24 : 0x1B; // 0x1B = H.264, 0x24 = HEVC
    final Uint8List section = Uint8List(21);
    final ByteData view = ByteData.sublistView(section);
    section[0] = 0x02; // table_id = PMT
    view.setUint16(1, 0xB012); // section_syntax_indicator=1, len=18 (0x12)
    view.setUint16(3, 0x0001); // program_number = 1
    section[5] = 0xC1; // version=0, current_next=1
    section[6] = 0x00; // section_number = 0
    section[7] = 0x00; // last_section_number = 0
    view.setUint16(8, 0xE100); // PCR PID = 0x0100 (Video stream PID)
    view.setUint16(10, 0xF000); // program_info_length = 0
    section[12] = streamType;
    view.setUint16(13, 0xE100); // Elementary PID = 0x0100
    view.setUint16(15, 0xF000); // ES_info_length = 0
    final int crc = _calculateCrc32(section, 0, 17);
    view.setUint32(17, crc);

    final Uint8List payload = Uint8List(22);
    payload[0] = 0x00; // pointer field
    payload.setRange(1, 22, section);
    return payload;
  }

  /// Gera a tabela PAT (Program Association Table) - PID 0x0000.
  Uint8List generatePat() {
    final Uint8List pkt = _createTsPacket(
      pid: 0x0000,
      payload: _cachedPatPayload,
      isStart: true,
      continuityCounter: _patCc,
    );
    _patCc = (_patCc + 1) & 0x0F;
    return pkt;
  }

  /// Gera a tabela PMT (Program Map Table) - PID 0x1000.
  Uint8List generatePmt() {
    final Uint8List pkt = _createTsPacket(
      pid: 0x1000,
      payload: isHevc ? _cachedPmtHevcPayload : _cachedPmtH264Payload,
      isStart: true,
      continuityCounter: _pmtCc,
    );
    _pmtCc = (_pmtCc + 1) & 0x0F;
    return pkt;
  }

  /// Empacota um quadro Annex-B em pacotes TS de 188 bytes usando um único buffer contíguo.
  /// Se [pts] for especificado, utiliza o PTS no clock de 90 kHz.
  /// Se [isIFrame] for verdadeiro, inclui o campo de adaptação com PCR no primeiro pacote TS.
  Uint8List muxFrame(
    Uint8List annexBData, {
    int? pts,
    bool isIFrame = false,
    int durationMs = 40,
  }) {
    if (annexBData.isEmpty) {
      return Uint8List(0);
    }

    final int currentPts = pts ?? _pts90khz;
    if (pts == null) {
      _pts90khz = (currentPts + (durationMs * 90)) & 0x1FFFFFFFF;
    }

    // Monta o cabeçalho PES com PTS (14 bytes)
    // 00 00 01 E0 [len=00 00] 80 80 05 [PTS 5 bytes]
    final Uint8List pesHeader = Uint8List(14);
    pesHeader[0] = 0x00;
    pesHeader[1] = 0x00;
    pesHeader[2] = 0x01;
    pesHeader[3] = 0xE0; // Video stream ID
    pesHeader[4] = 0x00; // Length = 0 (unbounded no TS)
    pesHeader[5] = 0x00;
    pesHeader[6] = 0x80;
    pesHeader[7] = 0x80; // PTS flag = 1
    pesHeader[8] = 0x05; // PES_header_data_length = 5

    final int ptsNorm = currentPts & 0x1FFFFFFFF;
    pesHeader[9] = 0x21 | (((ptsNorm >> 30) & 0x07) << 1);
    pesHeader[10] = (ptsNorm >> 22) & 0xFF;
    pesHeader[11] = 0x01 | (((ptsNorm >> 15) & 0x7F) << 1);
    pesHeader[12] = (ptsNorm >> 7) & 0xFF;
    pesHeader[13] = 0x01 | ((ptsNorm & 0x7F) << 1);

    final int totalLen = 14 + annexBData.length;
    final int firstPacketMax = isIFrame ? 176 : 184;
    final int remainingAfterFirst = totalLen - firstPacketMax;
    final int totalPackets = remainingAfterFirst <= 0
        ? 1
        : 1 + ((remainingAfterFirst + 183) ~/ 184);

    // Aloca todos os pacotes TS de 188 bytes de uma só vez (zero alocações intermediárias)
    final Uint8List out = Uint8List(totalPackets * 188);

    int pesOffset = 0;
    for (int pktIdx = 0; pktIdx < totalPackets; pktIdx++) {
      final bool isStart = pktIdx == 0;
      final bool sendPcr = isStart && isIFrame;
      final int maxPayload = sendPcr ? 176 : 184;
      final int remaining = totalLen - pesOffset;
      final int chunkSize = remaining > maxPayload ? maxPayload : remaining;
      final int pktBase = pktIdx * 188;

      out[pktBase] = 0x47; // Sync byte
      out[pktBase + 1] = (isStart ? 0x40 : 0x00) | 0x01; // PID 0x0100 high byte
      out[pktBase + 2] = 0x00; // PID 0x0100 low byte

      int payloadOffset;
      if (sendPcr) {
        const int baseAdaptationLen = 7;
        final int remainingForPad = 188 - 4 - 1 - baseAdaptationLen - chunkSize;
        final int padLen = remainingForPad > 0 ? remainingForPad : 0;
        final int totalAdaptationLen = baseAdaptationLen + padLen;

        out[pktBase + 3] = 0x30 | (_videoCc & 0x0F);
        out[pktBase + 4] = totalAdaptationLen & 0xFF;
        out[pktBase + 5] = 0x10; // PCR_flag = 1

        out[pktBase + 6] = (ptsNorm >> 25) & 0xFF;
        out[pktBase + 7] = (ptsNorm >> 17) & 0xFF;
        out[pktBase + 8] = (ptsNorm >> 9) & 0xFF;
        out[pktBase + 9] = (ptsNorm >> 1) & 0xFF;
        out[pktBase + 10] = ((ptsNorm & 0x01) << 7) | 0x7E;
        out[pktBase + 11] = 0x00;

        if (padLen > 0) {
          out.fillRange(pktBase + 12, pktBase + 12 + padLen, 0xFF);
        }
        payloadOffset = pktBase + 5 + totalAdaptationLen;
      } else {
        final int padLen = 184 - chunkSize;
        if (padLen == 0) {
          out[pktBase + 3] = 0x10 | (_videoCc & 0x0F);
          payloadOffset = pktBase + 4;
        } else if (padLen == 1) {
          out[pktBase + 3] = 0x30 | (_videoCc & 0x0F);
          out[pktBase + 4] = 0x00;
          payloadOffset = pktBase + 5;
        } else {
          out[pktBase + 3] = 0x30 | (_videoCc & 0x0F);
          out[pktBase + 4] = (padLen - 1) & 0xFF;
          out[pktBase + 5] = 0x00;
          if (padLen > 2) {
            out.fillRange(pktBase + 6, pktBase + 4 + padLen, 0xFF);
          }
          payloadOffset = pktBase + 4 + padLen;
        }
      }

      // Copia PES header (se estiver no início) e fatia de annexBData com setRange (memcpy nativo)
      int dstPos = payloadOffset;
      int bytesLeft = chunkSize;
      if (pesOffset < 14) {
        final int headerBytes = (14 - pesOffset) < bytesLeft
            ? (14 - pesOffset)
            : bytesLeft;
        out.setRange(dstPos, dstPos + headerBytes, pesHeader, pesOffset);
        dstPos += headerBytes;
        pesOffset += headerBytes;
        bytesLeft -= headerBytes;
      }
      if (bytesLeft > 0) {
        final int dataOffset = pesOffset - 14;
        out.setRange(dstPos, dstPos + bytesLeft, annexBData, dataOffset);
        pesOffset += bytesLeft;
      }

      _videoCc = (_videoCc + 1) & 0x0F;
    }

    return out;
  }

  /// Constrói um pacote de 188 bytes com adaptação e padding 0xFF se payload < 184 bytes (ou com PCR).
  static Uint8List _createTsPacket({
    required int pid,
    required Uint8List payload,
    required bool isStart,
    required int continuityCounter,
    int? pcr,
  }) {
    final Uint8List pkt = Uint8List(188);

    pkt[0] = 0x47; // Sync byte
    pkt[1] = (isStart ? 0x40 : 0x00) | ((pid >> 8) & 0x1F);
    pkt[2] = pid & 0xFF;

    if (pcr != null) {
      // Pacote TS com PCR no Adaptation Field (8 bytes mínimos: 1B len + 1B flags + 6B PCR)
      const int baseAdaptationLen = 7;
      final int remainingForPad = 188 - 4 - 1 - baseAdaptationLen - payload.length;
      final int padLen = remainingForPad > 0 ? remainingForPad : 0;
      final int totalAdaptationLen = baseAdaptationLen + padLen;

      pkt[3] = 0x30 | (continuityCounter & 0x0F);
      pkt[4] = totalAdaptationLen & 0xFF;
      pkt[5] = 0x10; // PCR_flag = 1

      // 6 bytes PCR: 33 bits program_clock_reference_base + 6 bits reserved + 9 bits ext=0
      final int pcrBase = pcr & 0x1FFFFFFFF;
      pkt[6] = (pcrBase >> 25) & 0xFF;
      pkt[7] = (pcrBase >> 17) & 0xFF;
      pkt[8] = (pcrBase >> 9) & 0xFF;
      pkt[9] = (pcrBase >> 1) & 0xFF;
      pkt[10] = ((pcrBase & 0x01) << 7) | 0x7E;
      pkt[11] = 0x00;

      // Padding adicional 0xFF dentro do adaptation field
      for (int i = 0; i < padLen; i++) {
        pkt[12 + i] = 0xFF;
      }

      final int payloadOffset = 4 + 1 + totalAdaptationLen;
      pkt.setRange(payloadOffset, payloadOffset + payload.length, payload);
      return pkt;
    }

    final int padLen = 188 - 4 - payload.length;

    if (padLen == 0) {
      // Sem adaptation field: cabeçalho de 4 bytes + 184 bytes payload
      pkt[3] = 0x10 | (continuityCounter & 0x0F);
      pkt.setRange(4, 188, payload);
    } else if (padLen == 1) {
      // Adaptation field de 1 byte (length = 0)
      pkt[3] = 0x30 | (continuityCounter & 0x0F);
      pkt[4] = 0x00; // adaptation_field_length = 0
      pkt.setRange(5, 188, payload);
    } else {
      // Adaptation field com padding 0xFF
      pkt[3] = 0x30 | (continuityCounter & 0x0F);
      pkt[4] = (padLen - 1) & 0xFF; // adaptation_field_length
      pkt[5] = 0x00; // flags = 0
      for (int i = 6; i < 4 + padLen; i++) {
        pkt[i] = 0xFF;
      }
      pkt.setRange(4 + padLen, 188, payload);
    }

    return pkt;
  }

  /// CRC-32 padrão MPEG-2 (polinômio 0x04C11DB7, valor inicial 0xFFFFFFFF).
  static int _calculateCrc32(Uint8List data, int offset, int length) {
    int crc = 0xFFFFFFFF;
    final int end = offset + length;
    for (int i = offset; i < end; i++) {
      crc ^= (data[i] << 24);
      for (int j = 0; j < 8; j++) {
        if ((crc & 0x80000000) != 0) {
          crc = ((crc << 1) ^ 0x04C11DB7) & 0xFFFFFFFF;
        } else {
          crc = (crc << 1) & 0xFFFFFFFF;
        }
      }
    }
    return crc;
  }
}
