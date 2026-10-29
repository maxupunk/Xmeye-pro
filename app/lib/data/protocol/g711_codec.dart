import 'dart:math' as math;
import 'dart:typed_data';

/// Codec ITU-T G.711 (A-law e μ-law) de alta performance com tabelas de busca O(1)
/// e utilitários de empacotamento para quadros de áudio Xiongmai (`00 00 01 FA`).
class G711Codec {
  const G711Codec._();

  /// Código de codec Xiongmai para G.711 A-law (`0x0E` = 14).
  static const int codecG711ALaw = 0x0E;

  /// Código de codec Xiongmai para G.711 μ-law (`0x07` ou `0x0D`).
  static const int codecG711ULaw = 0x07;
  static const int codecG711ULawAlt = 0x0D;

  /// Código de codec Xiongmai para PCM 16-bit bruto.
  static const int codecPcm16 = 0x01;

  /// Índice de taxa de amostragem Xiongmai para 8000 Hz (`0x02`).
  static const int sampleRateIndex8kHz = 0x02;

  /// Tabela pré-computada de 256 posições: byte A-law -> amostra PCM 16-bit assinada.
  static final Int16List _aLawToPcmTable = _buildALawTable();

  /// Tabela pré-computada de 256 posições: byte μ-law -> amostra PCM 16-bit assinada.
  static final Int16List _uLawToPcmTable = _buildULawTable();

  static Int16List _buildALawTable() {
    final Int16List table = Int16List(256);
    for (int i = 0; i < 256; i++) {
      final int input = i ^ 0x55;
      int mantissa = (input & 0x0F) << 4;
      final int segment = (input & 0x70) >> 4;
      switch (segment) {
        case 0:
          mantissa += 8;
        case 1:
          mantissa += 0x108;
        default:
          mantissa += 0x108;
          mantissa <<= (segment - 1);
      }
      table[i] = (input & 0x80) != 0 ? mantissa : -mantissa;
    }
    return table;
  }

  static Int16List _buildULawTable() {
    final Int16List table = Int16List(256);
    for (int i = 0; i < 256; i++) {
      final int ulaw = ~i & 0xFF;
      final int exponent = (ulaw >> 4) & 0x07;
      final int mantissa = ulaw & 0x0F;
      int sample = ((mantissa << 3) + 0x84) << exponent;
      sample -= 0x84;
      table[i] = (ulaw & 0x80) != 0 ? -sample : sample;
    }
    return table;
  }

  /// Converte índice de taxa de amostragem do cabeçalho `0xFA` Xiongmai para Hz.
  static int sampleRateFromXiongmaiIndex(int rateIndex) {
    return switch (rateIndex) {
      0x01 => 4000,
      0x02 => 8000,
      0x03 => 11025,
      0x04 => 16000,
      0x05 => 20000,
      0x06 => 22050,
      0x07 => 32000,
      0x08 => 44100,
      0x09 => 48000,
      _ => 8000,
    };
  }

  /// Remove cabeçalho adicional de voz Hisilicon de 4 bytes (`00 01 <words_le> 00`)
  /// caso esteja presente no início do payload do quadro `0xFA`.
  static Uint8List stripHisiliconSubheader(Uint8List payload) {
    if (payload.length >= 4 &&
        payload[0] == 0x00 &&
        payload[1] == 0x01 &&
        payload[3] == 0x00) {
      final int expectedBytes = payload[2] * 2;
      if (expectedBytes == payload.length - 4) {
        return Uint8List.sublistView(payload, 4);
      }
    }
    return payload;
  }

  /// Decodifica um quadro de áudio Xiongmai para PCM 16-bit assinado Little-Endian.
  static Uint8List decodeFrameToPcm16(
    Uint8List rawPayload, {
    int codecId = codecG711ALaw,
  }) {
    if (rawPayload.isEmpty) {
      return Uint8List(0);
    }
    final Uint8List clean = stripHisiliconSubheader(rawPayload);
    if (clean.isEmpty) {
      return Uint8List(0);
    }
    if (codecId == codecG711ULaw || codecId == codecG711ULawAlt) {
      return decodeULawToPcm16(clean, stripHeader: false);
    }
    if (codecId == codecPcm16) {
      return Uint8List.fromList(clean);
    }
    return decodeALawToPcm16(clean, stripHeader: false);
  }

  /// Decodifica bytes G.711 A-law (`8000 Hz`, 1 byte/amostra) em PCM 16-bit Little-Endian (`2` bytes/amostra).
  static Uint8List decodeALawToPcm16(
    Uint8List alawBytes, {
    bool stripHeader = true,
  }) {
    final Uint8List src =
        stripHeader ? stripHisiliconSubheader(alawBytes) : alawBytes;
    final int sampleCount = src.length;
    if (sampleCount == 0) {
      return Uint8List(0);
    }

    final Uint8List outBytes = Uint8List(sampleCount * 2);
    final ByteData bd = ByteData.sublistView(outBytes);
    for (int i = 0; i < sampleCount; i++) {
      final int pcmSample = _aLawToPcmTable[src[i]];
      bd.setInt16(i * 2, pcmSample, Endian.little);
    }
    return outBytes;
  }

  /// Decodifica bytes G.711 μ-law em PCM 16-bit Little-Endian (`2` bytes/amostra).
  static Uint8List decodeULawToPcm16(
    Uint8List ulawBytes, {
    bool stripHeader = true,
  }) {
    final Uint8List src =
        stripHeader ? stripHisiliconSubheader(ulawBytes) : ulawBytes;
    final int sampleCount = src.length;
    if (sampleCount == 0) {
      return Uint8List(0);
    }

    final Uint8List outBytes = Uint8List(sampleCount * 2);
    final ByteData bd = ByteData.sublistView(outBytes);
    for (int i = 0; i < sampleCount; i++) {
      final int pcmSample = _uLawToPcmTable[src[i]];
      bd.setInt16(i * 2, pcmSample, Endian.little);
    }
    return outBytes;
  }

  /// Codifica uma única amostra PCM 16-bit assinada (`-32768..32767`) em 1 byte G.711 A-law.
  static int encodeSampleToALaw(int pcmVal) {
    int pcm = pcmVal.clamp(-32768, 32767);
    int mask = 0xD5;
    if (pcm < 0) {
      pcm = -pcm - 1;
      mask = 0x55;
    }

    // Limita ao máximo representável em 13 bits lineares
    if (pcm > 32635) {
      pcm = 32635;
    }

    int aval;
    if (pcm >= 256) {
      int exponent = 7;
      for (int expMask = 0x4000;
          (pcm & expMask) == 0 && exponent > 1;
          exponent--, expMask >>= 1) {}
      final int mantissa = (pcm >> (exponent + 3)) & 0x0F;
      aval = (exponent << 4) | mantissa;
    } else {
      aval = pcm >> 4;
    }
    return (aval ^ mask) & 0xFF;
  }

  /// Codifica um buffer de amostras PCM 16-bit Little-Endian (`2` bytes/amostra)
  /// para G.711 A-law (`1` byte/amostra).
  static Uint8List encodePcm16ToALaw(Uint8List pcm16LeBytes) {
    final int sampleCount = pcm16LeBytes.length ~/ 2;
    if (sampleCount == 0) {
      return Uint8List(0);
    }

    final ByteData bd = ByteData.sublistView(pcm16LeBytes);
    final Uint8List out = Uint8List(sampleCount);
    for (int i = 0; i < sampleCount; i++) {
      final int sample = bd.getInt16(i * 2, Endian.little);
      out[i] = encodeSampleToALaw(sample);
    }
    return out;
  }

  /// Empacota um payload G.711 A-law com o cabeçalho proprietário Xiongmai de 8 bytes
  /// (`00 00 01 FA <codecId> <sampleRateIdx> <len_lo> <len_hi>`) esperado no `OPTalk` (`msg_id = 1432`).
  static Uint8List buildXiongmaiAudioFrame(
    Uint8List g711aPayload, {
    int codecId = codecG711ALaw,
    int sampleRateIndex = sampleRateIndex8kHz,
  }) {
    final int payloadLen = g711aPayload.length;
    final Uint8List frame = Uint8List(8 + payloadLen);
    frame[0] = 0x00;
    frame[1] = 0x00;
    frame[2] = 0x01;
    frame[3] = 0xFA;
    frame[4] = codecId & 0xFF;
    frame[5] = sampleRateIndex & 0xFF;
    frame[6] = payloadLen & 0xFF;
    frame[7] = (payloadLen >> 8) & 0xFF;
    frame.setRange(8, 8 + payloadLen, g711aPayload);
    return frame;
  }

  /// Codifica um bloco PCM 16-bit Little-Endian (8000 Hz, mono) em G.711 A-law e
  /// já o envolve no cabeçalho proprietário Xiongmai de 8 bytes (`00 00 01 FA 0E 02 <len_le>`).
  static Uint8List encodePcm16ToXiongmaiG711aFrame(Uint8List pcm16LeBytes) {
    final Uint8List g711a = encodePcm16ToALaw(pcm16LeBytes);
    return buildXiongmaiAudioFrame(g711a);
  }

  /// Calcula o nível RMS normalizado (`0.0` a `1.0`) de um buffer PCM 16-bit Little-Endian
  /// para alimentar indicadores visuais de microfone / áudio em tempo real.
  static double computePcm16NormalizedLevel(Uint8List pcm16LeBytes) {
    final int sampleCount = pcm16LeBytes.length ~/ 2;
    if (sampleCount == 0) {
      return 0.0;
    }
    final ByteData bd = ByteData.sublistView(pcm16LeBytes);
    double sumSquares = 0.0;
    for (int i = 0; i < sampleCount; i++) {
      final double sample = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sumSquares += sample * sample;
    }
    final double rms = math.sqrt(sumSquares / sampleCount);
    // Amplifica levemente para resposta visual confortável em voz normal
    return (rms * 3.2).clamp(0.0, 1.0);
  }
}

