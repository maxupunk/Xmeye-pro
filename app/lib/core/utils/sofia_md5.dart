import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

/// Utilitários criptográficos e de codificação do protocolo Xiongmai DVRIP.
abstract final class DvripCryptoUtils {
  static const String _sofiaAlphabet =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

  /// Calcula o hash proprietário "Sofia MD5" de 8 caracteres exigido pelo comando
  /// de login DVRIP (`msg_id = 1000`, equivalente a `FunSDK.DevMD5Encrypt`).
  static String sofiaMd5(String password) {
    final Uint8List utf8Bytes = Uint8List.fromList(utf8.encode(password));
    final List<int> digest = md5.convert(utf8Bytes).bytes;
    final StringBuffer buffer = StringBuffer();

    for (int i = 0; i < 8; i++) {
      final int sum = (digest[2 * i] & 0xFF) + (digest[2 * i + 1] & 0xFF);
      final int index = sum % 62;
      buffer.write(_sofiaAlphabet[index]);
    }
    return buffer.toString();
  }

  /// Converte um IP hexadecimal little-endian do protocolo `NetWork.NetCommon`
  /// (ex: `"0x0a00000a"`) para string IPv4 pontilhada (`"10.0.0.10"`).
  static String parseLittleEndianHexIp(String hexIp) {
    final String cleaned = hexIp.trim().toLowerCase().replaceFirst('0x', '');
    final int? value = int.tryParse(cleaned, radix: 16);
    if (value == null) {
      return '';
    }
    final int b1 = value & 0xFF;
    final int b2 = (value >> 8) & 0xFF;
    final int b3 = (value >> 16) & 0xFF;
    final int b4 = (value >> 24) & 0xFF;
    return '$b1.$b2.$b3.$b4';
  }

  /// Decodifica um payload de bytes JSON do NVR com fallback automático para
  /// Latin-1 (ISO-8859-1) quando há caracteres acentuados legados (ex: `"Terraço"`).
  static String decodePayloadString(Uint8List bytes) {
    int end = bytes.length;
    while (end > 0 && (bytes[end - 1] == 0x00 || bytes[end - 1] == 0x0A)) {
      end--;
    }
    final Uint8List slice = Uint8List.sublistView(bytes, 0, end);
    try {
      return utf8.decode(slice, allowMalformed: false).trim();
    } on FormatException {
      return latin1.decode(slice).trim();
    }
  }

  /// Extrai o objeto JSON principal de uma resposta DVRIP mesmo que haja lixo no final.
  static Map<String, dynamic>? tryParseJsonMap(Uint8List bytes) {
    final String text = decodePayloadString(bytes);
    final int start = text.indexOf('{');
    final int end = text.lastIndexOf('}');
    if (start == -1 || end == -1 || end <= start) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(text.substring(start, end + 1));
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

