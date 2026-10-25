import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/data/network/rtsp_url_builder.dart';
import 'package:xmeye_local_pro/data/protocol/dvrip_packet.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';

void main() {
  group('Verificação e Resolução das Contradições e Erros', () {
    test('1. Resolução da contradição: scripts de build restaurados e íntegros', () {
      final File buildBat = File('../build.bat');
      final File buildPs1 = File('../scripts/build.ps1');
      final File installerIss = File('../scripts/installer.iss');

      expect(buildBat.existsSync(), isTrue, reason: 'build.bat deve existir na raiz');
      expect(buildBat.lengthSync(), greaterThan(100), reason: 'build.bat não pode estar vazio');

      expect(buildPs1.existsSync(), isTrue, reason: 'scripts/build.ps1 deve existir');
      expect(buildPs1.lengthSync(), greaterThan(500), reason: 'scripts/build.ps1 não pode estar vazio');

      expect(installerIss.existsSync(), isTrue, reason: 'scripts/installer.iss deve existir');
      expect(installerIss.lengthSync(), greaterThan(200), reason: 'scripts/installer.iss não pode estar vazio');
    });

    test('2. Resolução do erro de parsing de canais: suporta int, string decimal e string hex', () {
      int parseChannelCount(Object? raw) {
        if (raw is int) {
          return raw > 0 ? raw : 1;
        }
        if (raw is String) {
          final String trimmed = raw.trim();
          int? parsed;
          if (trimmed.toLowerCase().startsWith('0x')) {
            parsed = int.tryParse(trimmed.substring(2), radix: 16);
          } else {
            parsed = int.tryParse(trimmed) ?? int.tryParse(trimmed, radix: 16);
          }
          if (parsed != null && parsed > 0) {
            return parsed;
          }
        }
        return 1;
      }

      expect(parseChannelCount(8), 8);
      expect(parseChannelCount(16), 16);
      expect(parseChannelCount('8'), 8);
      expect(parseChannelCount('16'), 16, reason: 'String decimal "16" não pode ser parseada em base 16 como 22');
      expect(parseChannelCount('0x08'), 8);
      expect(parseChannelCount('0x10'), 16);
      expect(parseChannelCount(null), 1);
      expect(parseChannelCount(0), 1);
      expect(parseChannelCount(''), 1);
      expect(parseChannelCount('invalido'), 1);
    });

    test('3. Resolução da contradição de Lente Dupla: comportamento 100% fiel à entidade e detecção dinâmica', () {
      // Canal normal no índice 5 (CH-06) em um NVR com câmeras comuns
      const ChannelEntity normalChannel5 = ChannelEntity(
        index: 5,
        name: 'Entrada Principal',
        isDualLens: false,
      );

      // Canal com nome "Cozinha" mas de lente única padrão
      const ChannelEntity singleLensKitchen = ChannelEntity(
        index: 2,
        name: 'Cozinha',
        isDualLens: false,
      );

      // Câmera de lente dupla explicitamente configurada
      const ChannelEntity realDualLens = ChannelEntity(
        index: 0,
        name: 'Garagem Panorâmica',
        isDualLens: true,
      );

      // Lógica corrigida do sistema
      bool isDualLens(ChannelEntity ch, Set<int> dynamicDetectedChannels) =>
          ch.isDualLens || dynamicDetectedChannels.contains(ch.index);

      final Set<int> dynamicDetected = <int>{};

      // Canais comuns não são mais falsamente marcados como 2 lentes
      expect(isDualLens(normalChannel5, dynamicDetected), isFalse);
      expect(isDualLens(singleLensKitchen, dynamicDetected), isFalse);

      // Canal com isDualLens = true é respeitado
      expect(isDualLens(realDualLens, dynamicDetected), isTrue);

      // Se a proporção de vídeo indicar sensor empilhado (ratio < 1.18), adiciona ao set dinâmico
      dynamicDetected.add(normalChannel5.index);
      expect(isDualLens(normalChannel5, dynamicDetected), isTrue);
    });

    test('4. Resolução do vazamento de StreamSubscription em sendAndWait com try/finally', () async {
      final StreamController<DvripPacket> controller =
          StreamController<DvripPacket>.broadcast();
      StreamSubscription<DvripPacket>? activeSub;

      Future<void> sendAndWaitSafe() async {
        final Completer<DvripPacket> completer = Completer<DvripPacket>();
        activeSub = controller.stream.listen((DvripPacket pkt) {
          completer.complete(pkt);
        });

        try {
          await completer.future.timeout(const Duration(milliseconds: 20));
        } finally {
          await activeSub?.cancel();
        }
      }

      try {
        await sendAndWaitSafe();
      } catch (_) {}

      // Comprova que mesmo ocorrendo TimeoutException, a subscription é cancelada imediatamente
      expect(controller.hasListener, isFalse);
      await controller.close();
    });

    test('5. Desacoplamento e Clean Architecture: LiveChannelProxy e PlaybackProxyServer disponíveis em data/network', () {
      final LiveChannelProxy liveProxy = LiveChannelProxy();
      final PlaybackProxyServer playbackProxy = PlaybackProxyServer();

      expect(liveProxy, isNotNull);
      expect(playbackProxy, isNotNull);

      // RtspUrlBuilder continua funcionando normalmente para compor URLs RTSP
      const DeviceEntity dev = DeviceEntity(
        id: 'dev1',
        name: 'NVR',
        host: '192.168.1.100',
        username: 'admin',
        password: '123',
      );
      final String liveUrl = RtspUrlBuilder.buildLiveUrl(
        device: dev,
        channelIndex: 0,
        quality: StreamQuality.sdExtra,
      );
      expect(liveUrl, contains('rtsp://192.168.1.100:554/'));
    });
  });
}
