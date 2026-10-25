import 'dart:typed_data';

/// Tipo de quadro encapsulado no fluxo de mídia Xiongmai (`msg_id = 1412` / `1422`).
enum XiongmaiFrameType {
  videoIFrame, // 0xFC (H.264/H.265) ou 0xFE - Header de 16 bytes
  videoPFrame, // 0xFD - Header de 8 bytes
  audioFrame, // 0xFA - Header de 8 bytes (G.711A)
  infoFrame, // 0xF9 - Header de 8 bytes
}

/// Quadro individual extraído do fluxo proprietário Xiongmai.
class XiongmaiFrame {
  final XiongmaiFrameType type;
  final int marker;
  final String codec; // 'h264' ou 'hevc'
  final Uint8List data;

  const XiongmaiFrame({
    required this.type,
    required this.marker,
    this.codec = 'h264',
    required this.data,
  });

  bool get isVideo =>
      type == XiongmaiFrameType.videoIFrame ||
      type == XiongmaiFrameType.videoPFrame;
}

/// Demuxer binário para o formato proprietário Xiongmai (`00 00 01 FC/FE/FD/FA/F9`).
/// Converte pacotes `OPMonitor` (1412) e `OPPlayBack` (1422) em H.264/H.265 Annex-B puro.
class XiongmaiDemuxer {
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  String _detectedCodec = 'h264';

  /// Retorna `'hevc'` se o canal for H.265 (`byte[4] == 0x03`) ou `'h264'` (`byte[4] == 0x02`).
  String get detectedCodec => _detectedCodec;

  /// Alimenta novos bytes brutos de pacotes `1412`/`1422` e retorna os quadros demuxados.
  List<XiongmaiFrame> pushChunk(Uint8List chunk) {
    if (chunk.isEmpty) {
      return const <XiongmaiFrame>[];
    }
    _buffer.add(chunk);
    final Uint8List bytes = _buffer.takeBytes();
    final List<XiongmaiFrame> frames = <XiongmaiFrame>[];
    int pos = 0;

    while (pos + 8 <= bytes.length) {
      if (bytes[pos] != 0x00 ||
          bytes[pos + 1] != 0x00 ||
          bytes[pos + 2] != 0x01) {
        final int nextIdx = _findStartCode(bytes, pos + 1);
        if (nextIdx == -1) {
          pos = bytes.length - 3;
          if (pos < 0) {
            pos = 0;
          }
          break;
        }
        pos = nextIdx;
        if (pos + 8 > bytes.length) {
          break;
        }
      }

      final int marker = bytes[pos + 3];
      if (marker == 0xFC || marker == 0xFE) {
        // I-Frame: cabeçalho de 16 bytes, byte[4] = codec (0x02=H264, 0x03=HEVC ou 0x53 em HD), uint32 len em 12..15
        if (pos + 16 > bytes.length) {
          break;
        }
        final int codecByte = bytes[pos + 4];
        final int codecType = codecByte & 0x0F;
        if (codecType == 0x03 || marker == 0xFE) {
          _detectedCodec = 'hevc';
        } else if (codecType == 0x02) {
          _detectedCodec = 'h264';
        }
        final ByteData view = ByteData.sublistView(bytes, pos, pos + 16);
        final int payloadLen = view.getUint32(12, Endian.little);
        if (payloadLen <= 0 || payloadLen > 8 * 1024 * 1024) {
          pos += 4;
          continue;
        }
        if (pos + 16 + payloadLen > bytes.length) {
          break;
        }
        final Uint8List payload = Uint8List.fromList(
          Uint8List.sublistView(bytes, pos + 16, pos + 16 + payloadLen),
        );

        // Inspeção profunda do cabeçalho NAL para garantir 100% de precisão de codec
        if (payload.length > 4) {
          final int sc = payload[2] == 0x01
              ? 3
              : (payload[3] == 0x01 ? 4 : 0);
          if (sc > 0 && payload.length > sc) {
            final int nalByte = payload[sc];
            final int hevcNal = (nalByte >> 1) & 0x3F;
            if (hevcNal >= 32 && hevcNal <= 34) {
              _detectedCodec = 'hevc';
            } else if ((nalByte & 0x1F) == 7) {
              _detectedCodec = 'h264';
            }
          }
        }

        frames.add(
          XiongmaiFrame(
            type: XiongmaiFrameType.videoIFrame,
            marker: marker,
            codec: _detectedCodec,
            data: payload,
          ),
        );
        pos += 16 + payloadLen;
      } else if (marker == 0xFD) {
        // P-Frame: cabeçalho de 8 bytes, tamanho uint32 LE nos bytes 4..7
        final ByteData view = ByteData.sublistView(bytes, pos, pos + 8);
        final int payloadLen = view.getUint32(4, Endian.little);
        if (payloadLen <= 0 || payloadLen > 4 * 1024 * 1024) {
          pos += 4;
          continue;
        }
        if (pos + 8 + payloadLen > bytes.length) {
          break;
        }
        final Uint8List payload = Uint8List.fromList(
          Uint8List.sublistView(bytes, pos + 8, pos + 8 + payloadLen),
        );
        frames.add(
          XiongmaiFrame(
            type: XiongmaiFrameType.videoPFrame,
            marker: marker,
            codec: _detectedCodec,
            data: payload,
          ),
        );
        pos += 8 + payloadLen;
      } else if (marker == 0xFA || marker == 0xF9) {
        // Áudio (0xFA) ou Info (0xF9): cabeçalho de 8 bytes, tamanho uint16 LE nos bytes 6..7
        final ByteData view = ByteData.sublistView(bytes, pos, pos + 8);
        final int payloadLen = view.getUint16(6, Endian.little);
        if (pos + 8 + payloadLen > bytes.length) {
          break;
        }
        final Uint8List payload = Uint8List.fromList(
          Uint8List.sublistView(bytes, pos + 8, pos + 8 + payloadLen),
        );
        frames.add(
          XiongmaiFrame(
            type: marker == 0xFA
                ? XiongmaiFrameType.audioFrame
                : XiongmaiFrameType.infoFrame,
            marker: marker,
            codec: _detectedCodec,
            data: payload,
          ),
        );
        pos += 8 + payloadLen;
      } else {
        pos += 4;
      }
    }

    if (pos < bytes.length) {
      _buffer.add(Uint8List.sublistView(bytes, pos));
    }
    return frames;
  }

  /// Extrai diretamente os bytes de vídeo H.264/H.265 Annex-B limpos.
  Uint8List extractAnnexBVideo(Uint8List chunk) {
    final List<XiongmaiFrame> frames = pushChunk(chunk);
    if (frames.isEmpty) {
      return Uint8List(0);
    }
    final BytesBuilder out = BytesBuilder(copy: false);
    for (final XiongmaiFrame frame in frames) {
      if (frame.isVideo) {
        out.add(frame.data);
      }
    }
    return out.takeBytes();
  }

  static int _findStartCode(Uint8List bytes, int startOffset) {
    final int limit = bytes.length - 4;
    for (int i = startOffset; i <= limit; i++) {
      if (bytes[i] == 0x00 &&
          bytes[i + 1] == 0x00 &&
          bytes[i + 2] == 0x01) {
        final int m = bytes[i + 3];
        if (m == 0xFC || m == 0xFD || m == 0xFE || m == 0xFA || m == 0xF9) {
          return i;
        }
      }
    }
    return -1;
  }

  void clear() => _buffer.clear();
}
