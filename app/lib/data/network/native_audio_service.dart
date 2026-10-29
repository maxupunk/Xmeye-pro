import 'dart:async';

import 'package:flutter/services.dart';

import '../protocol/g711_codec.dart';
import '../protocol/xiongmai_demuxer.dart';

/// Serviço de áudio de baixa latência para reprodução de áudio das câmeras (PCM 16-bit
/// decodificado de G.711A/G.711U `0xFA`) e captura de microfone para Intercom (`OPTalk`).
class NativeAudioService {
  static final NativeAudioService instance = NativeAudioService._internal();

  static const MethodChannel _channel = MethodChannel('xmeye_local_pro/audio');

  final StreamController<Uint8List> _micChunkController =
      StreamController<Uint8List>.broadcast();

  bool _initialized = false;
  bool _isMicCapturing = false;
  bool _suppressPlaybackForTalk = false;

  NativeAudioService._internal() {
    _ensureHandlerInstalled();
  }

  /// Fluxo de pacotes PCM 16-bit Little-Endian (8000 Hz, mono, 640 bytes = 40ms)
  /// capturados do microfone nativo (Android `AudioRecord` / Windows `waveIn`).
  Stream<Uint8List> get micChunkStream => _micChunkController.stream;

  bool get isMicCapturing => _isMicCapturing;
  bool get isPlaybackSuppressedForTalk => _suppressPlaybackForTalk;

  void _ensureHandlerInstalled() {
    if (_initialized) {
      return;
    }
    _initialized = true;
    try {
      _channel.setMethodCallHandler(_handleNativeCall);
    } catch (_) {
      // Ignora em ambiente de teste sem ServicesBinding inicializado
      _initialized = false;
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onMicPcmChunk') {
      final Object? raw = call.arguments;
      if (raw is Uint8List && raw.isNotEmpty) {
        if (!_micChunkController.isClosed) {
          _micChunkController.add(raw);
        }
      } else if (raw is List<int> && raw.isNotEmpty) {
        if (!_micChunkController.isClosed) {
          _micChunkController.add(Uint8List.fromList(raw));
        }
      }
    }
    return null;
  }

  /// Define se a saída de áudio da câmera deve ser temporariamente silenciada
  /// durante a transmissão de voz do Intercom (evita microfonia/eco).
  void setTalkbackSuppression(bool suppress) {
    _suppressPlaybackForTalk = suppress;
    if (suppress) {
      unawaited(stopPlayback());
    }
  }

  /// Decodifica um quadro `0xFA` Xiongmai (`G.711A` / `G.711U` / `PCM16`) e envia
  /// para reprodução imediata no alto-falante nativo.
  Future<void> playXiongmaiFrame(XiongmaiFrame frame) async {
    if (_suppressPlaybackForTalk || !frame.isAudio || frame.data.isEmpty) {
      return;
    }
    final Uint8List pcm16 = G711Codec.decodeFrameToPcm16(
      frame.data,
      codecId: frame.audioCodecId,
    );
    if (pcm16.isEmpty) {
      return;
    }
    await playPcm16(pcm16, sampleRate: frame.audioSampleRate);
  }

  /// Reproduz amostras PCM 16-bit Little-Endian mono na taxa especificada (padrão 8000 Hz).
  Future<void> playPcm16(
    Uint8List pcm16Bytes, {
    int sampleRate = 8000,
  }) async {
    if (_suppressPlaybackForTalk || pcm16Bytes.isEmpty) {
      return;
    }
    _ensureHandlerInstalled();
    try {
      await _channel.invokeMethod<bool>(
        'playPcm16',
        <String, dynamic>{
          'data': pcm16Bytes,
          'sampleRate': sampleRate,
        },
      );
    } catch (_) {}
  }

  /// Interrompe e limpa o buffer de reprodução de áudio nativo.
  Future<void> stopPlayback() async {
    _ensureHandlerInstalled();
    try {
      await _channel.invokeMethod<bool>('stopPlayback');
    } catch (_) {}
  }

  /// Inicia captura do microfone em 8000 Hz, 16-bit PCM Mono (blocos de 640 bytes = 40ms).
  /// Solicita permissão `RECORD_AUDIO` em tempo de execução no Android se necessário.
  Future<bool> startMicCapture({
    int sampleRate = 8000,
    int chunkBytes = 640,
  }) async {
    _ensureHandlerInstalled();
    try {
      final bool? started = await _channel.invokeMethod<bool>(
        'startMicCapture',
        <String, dynamic>{
          'sampleRate': sampleRate,
          'chunkBytes': chunkBytes,
        },
      );
      _isMicCapturing = started == true;
      return _isMicCapturing;
    } catch (_) {
      _isMicCapturing = false;
      return false;
    }
  }

  /// Encerra a captura do microfone nativo.
  Future<void> stopMicCapture() async {
    _isMicCapturing = false;
    _ensureHandlerInstalled();
    try {
      await _channel.invokeMethod<bool>('stopMicCapture');
    } catch (_) {}
  }
}

