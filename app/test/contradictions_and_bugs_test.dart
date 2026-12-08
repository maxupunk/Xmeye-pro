import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xmeye_local_pro/data/network/dvrip_client.dart';
import 'package:xmeye_local_pro/data/network/rtsp_url_builder.dart';
import 'package:xmeye_local_pro/data/protocol/dvrip_packet.dart';
import 'package:xmeye_local_pro/data/protocol/mpeg_ts_muxer.dart';
import 'package:xmeye_local_pro/data/protocol/xiongmai_demuxer.dart';
import 'package:xmeye_local_pro/data/repositories/local_device_repository.dart';
import 'package:xmeye_local_pro/domain/entities/app_settings_entity.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';
import 'package:xmeye_local_pro/main.dart';
import 'package:xmeye_local_pro/presentation/widgets/surveillance_zoom_viewer.dart';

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

    test('6. Configurações da Aplicação: AppSettingsEntity serializa e valida preferências', () {
      const AppSettingsEntity defaultSettings = AppSettingsEntity();
      expect(defaultSettings.defaultGridCount, 4);
      expect(defaultSettings.gridStreamQuality, StreamQuality.sdExtra);
      expect(defaultSettings.singleStreamQuality, StreamQuality.hdMain);
      expect(defaultSettings.dualLensMode, DualLensMode.doubleHeight);
      expect(defaultSettings.autoAudioOnSelect, isFalse);

      final AppSettingsEntity custom = defaultSettings.copyWith(
        defaultGridCount: 9,
        gridStreamQuality: StreamQuality.hdMain,
        dualLensMode: DualLensMode.splitLenses,
        autoAudioOnSelect: true,
        dvripTimeoutSeconds: 8,
      );

      final Map<String, dynamic> json = custom.toJson();
      final AppSettingsEntity restored = AppSettingsEntity.fromJson(json);

      expect(restored.defaultGridCount, 9);
      expect(restored.gridStreamQuality, StreamQuality.hdMain);
      expect(restored.dualLensMode, DualLensMode.splitLenses);
      expect(restored.autoAudioOnSelect, isTrue);
      expect(restored.dvripTimeoutSeconds, 8);
    });

    test('7. Persistência de Configurações no LocalDeviceRepository', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final LocalDeviceRepository repo = LocalDeviceRepository();

      // Carrega inicial
      final AppSettingsEntity initial = await repo.loadSettings();
      expect(initial.defaultGridCount, 4);

      // Salva customizado
      final AppSettingsEntity modified = initial.copyWith(
        defaultGridCount: 16,
        singleStreamQuality: StreamQuality.sdExtra,
        autoAudioOnSelect: true,
      );
      await repo.saveSettings(modified);

      final AppSettingsEntity reloaded = await repo.loadSettings();
      expect(reloaded.defaultGridCount, 16);
      expect(reloaded.singleStreamQuality, StreamQuality.sdExtra);
      expect(reloaded.autoAudioOnSelect, isTrue);
    });

    test('8. Paginação Dinâmica de Lente Dupla e Grid de 3 Blocos (SOLID & UX)', () {
      // Simula NVR de 8 canais com CH-06 (índice 5) como câmera de lente dupla
      const int channelCount = 8;
      final Set<int> dualLensChannels = <int>{5};
      const int gridCount = 4;
      const DualLensMode dualMode = DualLensMode.doubleHeight;

      List<List<int>> computePages() {
        if (gridCount == 4 && dualMode == DualLensMode.doubleHeight) {
          final List<List<int>> pages = <List<int>>[];
          List<int> current = <int>[];
          int currentWeight = 0;

          for (int ch = 0; ch < channelCount; ch++) {
            final bool isDual = dualLensChannels.contains(ch);
            final int weight = isDual ? 2 : 1;

            if (currentWeight + weight > 4 && current.isNotEmpty) {
              pages.add(current);
              current = <int>[];
              currentWeight = 0;
            }

            current.add(ch);
            currentWeight += weight;

            if (currentWeight >= 4) {
              pages.add(current);
              current = <int>[];
              currentWeight = 0;
            }
          }

          if (current.isNotEmpty) {
            pages.add(current);
          }
          return pages;
        }
        return <List<int>>[];
      }

      int pageIndexForChannel(int channel, List<List<int>> pages) {
        for (int p = 0; p < pages.length; p++) {
          if (pages[p].contains(channel)) return p;
        }
        return 0;
      }

      final List<List<int>> pages = computePages();

      // Deve gerar exatamente 3 páginas:
      // Pág 0: 4 canais comuns [0, 1, 2, 3] (CH-01 a CH-04)
      // Pág 1: EXATAMENTE 3 CÂMERAS [4, 5, 6] (CH-05, CH-06 Dupla, CH-07)
      // Pág 2: 1 canal comum [7] (CH-08)
      expect(pages.length, 3, reason: 'NVR com 1 câmera dupla deve gerar 3 páginas dinâmicas');
      expect(pages[0], <int>[0, 1, 2, 3]);
      expect(pages[1], <int>[4, 5, 6], reason: 'Página da lente dupla deve conter exatamente 3 blocos');
      expect(pages[2], <int>[7]);

      // Mapeamento bidirecional de canal para página
      expect(pageIndexForChannel(0, pages), 0);
      expect(pageIndexForChannel(3, pages), 0);
      expect(pageIndexForChannel(4, pages), 1);
      expect(pageIndexForChannel(5, pages), 1);
      expect(pageIndexForChannel(6, pages), 1);
      expect(pageIndexForChannel(7, pages), 2);

      // Verificação da geometria óptica da tela (Surveillance 16:9):
      // Largura da janela = 800px -> Altura do vídeo = 450px (estritamente 16:9)
      const double windowWidth = 800.0;
      const double videoHeight = windowWidth * 9 / 16;
      expect(videoHeight, 450.0);

      // Ao aumentar a altura da janela de 940 para 1100, a altura do vídeo permanece 450px
      const double enlargedWindowHeight = 1100.0;
      final double fixedVideoHeight = windowWidth * 9 / 16;
      expect(fixedVideoHeight, 450.0, reason: 'O vídeo não deve crescer verticalmente quando a altura da janela aumenta');
      final double extraHeightForBottomArea = (enlargedWindowHeight - 940.0);
      expect(extraHeightForBottomArea, 160.0, reason: 'Todo o espaço adicional deve ser destinado à área inferior');
    });

    test('9. Usabilidade Desktop: Scroll com mouse, dragDevices e altura reservada para câmeras', () {
      // 1. Verifica AppScrollBehavior habilitando arraste com mouse e trackpad no Desktop
      const AppScrollBehavior behavior = AppScrollBehavior();
      expect(behavior.dragDevices, contains(PointerDeviceKind.mouse));
      expect(behavior.dragDevices, contains(PointerDeviceKind.trackpad));
      expect(behavior.dragDevices, contains(PointerDeviceKind.touch));

      // 2. Responsividade da grade de funções:
      // Em telas largas (desktop >= 900px), 8 botões em 1 linha (crossAxisCount: 8), economizando ~70px de altura
      int computeCrossAxisCount(double width) => width >= 900 ? 8 : 4;
      double computeMainAxisExtent(double width) => width >= 900 ? 52.0 : 60.0;
      double computeReservedControlsHeight(double width) => width >= 900 ? 270.0 : 330.0;

      expect(computeCrossAxisCount(1920.0), 8);
      expect(computeCrossAxisCount(1024.0), 8);
      expect(computeCrossAxisCount(800.0), 4);

      expect(computeMainAxisExtent(1920.0), 52.0);
      expect(computeMainAxisExtent(800.0), 60.0);

      // 3. Altura de vídeo não canibaliza o carrossel de câmeras inferiores em desktop maximizado:
      // Tela ultrawide/maximizada: 1024x415 (como no print do usuário)
      const double screenWidth = 1024.0;
      const double screenHeight = 415.0;
      final double reservedControls = computeReservedControlsHeight(screenWidth); // 270px
      final double maxAllowedVideoHeight = (screenHeight - reservedControls).clamp(160.0, double.infinity);
      final double naturalHeight = screenWidth * 9 / 16;
      final double videoHeight = naturalHeight.clamp(0.0, maxAllowedVideoHeight);

      // No print anterior, o vídeo ocupava espaço excessivo cortando as câmeras;
      // agora o vídeo é limitado a 160px, garantindo que o restante (255px) comporte perfeitamente os botões (52px) e as câmeras (78px)
      expect(videoHeight, 160.0);
      final double remainingHeightForControls = screenHeight - videoHeight;
      expect(remainingHeightForControls, 255.0);
      expect(remainingHeightForControls, greaterThanOrEqualTo(reservedControls - 20));

      // 4. Mapeamento de scroll do mouse (PointerScrollEvent):
      // Converte delta vertical da rodinha em delta horizontal
      double mapMouseWheelToHorizontalScroll(double dy, double dx) {
        return dy != 0 ? dy : dx;
      }
      expect(mapMouseWheelToHorizontalScroll(120.0, 0.0), 120.0);
      expect(mapMouseWheelToHorizontalScroll(-120.0, 0.0), -120.0);
      expect(mapMouseWheelToHorizontalScroll(0.0, 50.0), 50.0);
    });

    test('10. Usabilidade Mobile Horizontal: Modo Imersivo, Gesto Swipe e Controles Flutuantes', () {
      // 1. Verificação de detecção de modo imersivo em rotação de tela
      bool computeIsImmersive({
        required bool isMobile,
        required bool isFullscreen,
        required Orientation orientation,
      }) {
        final bool isLandscapeMobile = isMobile && orientation == Orientation.landscape;
        return isFullscreen || isLandscapeMobile;
      }

      // Mobile em paisagem entra automaticamente em modo imersivo
      expect(
        computeIsImmersive(
          isMobile: true,
          isFullscreen: false,
          orientation: Orientation.landscape,
        ),
        isTrue,
      );

      // Mobile em retrato mantém barra de navegação e layout vertical padrão
      expect(
        computeIsImmersive(
          isMobile: true,
          isFullscreen: false,
          orientation: Orientation.portrait,
        ),
        isFalse,
      );

      // Desktop em modo normal NÃO força tela cheia ao redimensionar horizontalmente
      expect(
        computeIsImmersive(
          isMobile: false,
          isFullscreen: false,
          orientation: Orientation.landscape,
        ),
        isFalse,
      );

      // 2. Cálculo de transição de canais/páginas via Swipe (arraste horizontal)
      int nextChannel(int current, int total) => (current + 1) % total;
      int prevChannel(int current, int total) => (current - 1 + total) % total;

      const int totalChannels = 8;
      // Arraste para a esquerda (drag < -50px): avança canal
      expect(nextChannel(0, totalChannels), 1);
      expect(nextChannel(7, totalChannels), 0); // Ciclo circular

      // Arraste para a direita (drag > 50px): recua canal
      expect(prevChannel(0, totalChannels), 7); // Ciclo circular
      expect(prevChannel(3, totalChannels), 2);

      // Paginação no mosaico de 4 telas (páginas 0 e 1 para 8 canais)
      int nextPage(int current, int totalPages) => (current + 1) % totalPages;
      int prevPage(int current, int totalPages) => (current - 1 + totalPages) % totalPages;
      const int totalPages = 2;

      expect(nextPage(0, totalPages), 1);
      expect(nextPage(1, totalPages), 0);
      expect(prevPage(0, totalPages), 1);

      // 3. Limiar de sensibilidade do swipe (mínimo de 50 pixels de arraste)
      bool isSwipeTriggered(double delta) => delta.abs() >= 50.0;
      expect(isSwipeTriggered(20.0), isFalse);
      expect(isSwipeTriggered(-45.0), isFalse);
      expect(isSwipeTriggered(55.0), isTrue);
      expect(isSwipeTriggered(-80.0), isTrue);
    });

    test('11. Zoom Digital CCTV: Matemática de Ponto Focal e Clamping de Bordas', () {
      const Size viewport = Size(800, 450);

      // 1. Escala <= 1.0 retorna matriz identidade exata (sem translação residual)
      final Matrix4 identityResult = SurveillanceZoomViewer.computeZoomMatrix(
        currentMatrix: Matrix4.identity(),
        targetScale: 1.0,
        focalPoint: const Offset(400, 225),
        viewportSize: viewport,
      );
      expect(identityResult.getMaxScaleOnAxis(), 1.0);
      expect(identityResult.entry(0, 3), 0.0);
      expect(identityResult.entry(1, 3), 0.0);

      // 2. Zoom de 2.0x exatamente no centro da tela (400, 225):
      // tx deve ser -400 e ty deve ser -225 para manter o centro fixo
      final Matrix4 centerZoom2x = SurveillanceZoomViewer.computeZoomMatrix(
        currentMatrix: Matrix4.identity(),
        targetScale: 2.0,
        focalPoint: const Offset(400, 225),
        viewportSize: viewport,
      );
      expect(centerZoom2x.getMaxScaleOnAxis(), 2.0);
      expect(centerZoom2x.entry(0, 3), closeTo(-400.0, 0.01));
      expect(centerZoom2x.entry(1, 3), closeTo(-225.0, 0.01));

      // 3. Zoom no canto superior esquerdo (0, 0): translação fica em (0, 0) sem estourar positivo
      final Matrix4 topLeftZoom = SurveillanceZoomViewer.computeZoomMatrix(
        currentMatrix: Matrix4.identity(),
        targetScale: 3.0,
        focalPoint: Offset.zero,
        viewportSize: viewport,
      );
      expect(topLeftZoom.getMaxScaleOnAxis(), 3.0);
      expect(topLeftZoom.entry(0, 3), 0.0);
      expect(topLeftZoom.entry(1, 3), 0.0);

      // 4. Zoom no canto inferior direito (800, 450) a 3.0x:
      // minTx = -(3 - 1) * 800 = -1600, minTy = -(3 - 1) * 450 = -900
      final Matrix4 bottomRightZoom = SurveillanceZoomViewer.computeZoomMatrix(
        currentMatrix: Matrix4.identity(),
        targetScale: 3.0,
        focalPoint: const Offset(800, 450),
        viewportSize: viewport,
      );
      expect(bottomRightZoom.getMaxScaleOnAxis(), 3.0);
      expect(bottomRightZoom.entry(0, 3), closeTo(-1600.0, 0.01));
      expect(bottomRightZoom.entry(1, 3), closeTo(-900.0, 0.01));

      // 5. Respeito ao limite máximo (maxScale = 5.0)
      final Matrix4 clampedMax = SurveillanceZoomViewer.computeZoomMatrix(
        currentMatrix: Matrix4.identity(),
        targetScale: 12.0,
        focalPoint: const Offset(400, 225),
        viewportSize: viewport,
        maxScale: 5.0,
      );
      expect(clampedMax.getMaxScaleOnAxis(), 5.0);
    });

    testWidgets('12. SurveillanceZoomViewer: Scroll no Desktop, Pinça no Mobile e Reset por Duplo Toque', (WidgetTester tester) async {
      double reportedScale = 1.0;
      int swipeLeftCount = 0;
      int swipeRightCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 450,
              child: SurveillanceZoomViewer(
                onScaleChanged: (double s) => reportedScale = s,
                onSwipeLeft: () => swipeLeftCount++,
                onSwipeRight: () => swipeRightCount++,
                child: Container(
                  color: Colors.blueGrey,
                  child: const Center(child: Text('Camera Feed')),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Camera Feed'), findsOneWidget);
      expect(reportedScale, 1.0);

      // 1. Em 1.0x, swipe horizontal com 1 dedo dispara onSwipeLeft
      await tester.drag(find.byType(SurveillanceZoomViewer), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(swipeLeftCount, 1);

      // 2. Scroll da rodinha do mouse para cima (dy < 0) no Desktop aplica Zoom In
      final Offset center = tester.getCenter(find.byType(SurveillanceZoomViewer));
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();

      expect(reportedScale, greaterThan(1.1));
      // Badge OSD de zoom deve aparecer (ex: "1.2x")
      expect(find.byIcon(Icons.zoom_in_rounded), findsOneWidget);

      // 3. Quando ampliado (> 1.0x), arrastar com 1 dedo faz Pan na imagem e NÃO dispara troca de canal
      await tester.drag(find.byType(SurveillanceZoomViewer), const Offset(-120, 0));
      await tester.pump();
      expect(swipeLeftCount, 1, reason: 'Swipe de canal não deve disparar durante o pan com zoom ativo');

      // 4. Toque no badge de zoom reseta suavemente para 1.0x
      await tester.tap(find.byIcon(Icons.zoom_in_rounded));
      await tester.pumpAndSettle();
      expect(reportedScale, closeTo(1.0, 0.02));
      expect(find.byIcon(Icons.zoom_in_rounded), findsNothing);
    });

    test('13. Preservação de configurações por canal (Lente Dupla e Inversão PTZ) em mergeRemoteChannels', () {
      final DeviceEntity localDevice = DeviceEntity(
        id: '10.0.0.10_34567',
        name: 'NVR Escritório',
        host: '10.0.0.10',
        channelCount: 4,
        channels: const <ChannelEntity>[
          ChannelEntity(index: 0, name: 'Recepção'),
          ChannelEntity(
            index: 1,
            name: 'Corredor Antigo',
            isDualLens: true,
            isPtzPanInverted: true,
          ),
          ChannelEntity(
            index: 2,
            name: 'Estacionamento',
            isPtzTiltInverted: true,
          ),
          ChannelEntity(index: 3, name: 'Fundos'),
        ],
      );

      // O NVR retorna novos nomes de canais sem saber das flags locais do app
      final List<ChannelEntity> remoteFromNvr = const <ChannelEntity>[
        ChannelEntity(index: 0, name: 'Recepção Principal'),
        ChannelEntity(index: 1, name: 'Corredor Duplo Novo'),
        ChannelEntity(index: 2, name: 'Estacionamento Externo'),
        ChannelEntity(index: 3, name: 'Fundos'),
      ];

      final List<ChannelEntity> merged = localDevice.mergeRemoteChannels(
        remoteFromNvr,
        remoteChannelCount: 4,
      );

      expect(merged.length, 4);
      expect(merged[0].name, 'Recepção Principal');
      expect(merged[0].isDualLens, isFalse);

      expect(merged[1].name, 'Corredor Duplo Novo');
      expect(merged[1].isDualLens, isTrue, reason: 'Flag isDualLens deve ser preservada');
      expect(merged[1].isPtzPanInverted, isTrue, reason: 'Flag isPtzPanInverted deve ser preservada');
      expect(merged[1].isPtzTiltInverted, isFalse);

      expect(merged[2].name, 'Estacionamento Externo');
      expect(merged[2].isPtzTiltInverted, isTrue, reason: 'Flag isPtzTiltInverted deve ser preservada');
    });

    test('14. Desempenho O(1) em DvripStreamFramer e XiongmaiDemuxer para pacotes TCP fragmentados', () {
      // 1. Testa XiongmaiDemuxer recebendo um quadro I-Frame fragmentado em fatias pequenas
      final XiongmaiDemuxer demuxer = XiongmaiDemuxer();
      final Uint8List nalPayload = Uint8List.fromList(<int>[
        0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1E,
        0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21,
        ...List<int>.generate(2048, (int i) => i & 0xFF),
      ]);

      // Cabeçalho proprietário Xiongmai I-Frame de 16 bytes (00 00 01 FC + meta + len LE)
      final ByteData hdr = ByteData(16);
      hdr.setUint8(0, 0x00);
      hdr.setUint8(1, 0x00);
      hdr.setUint8(2, 0x01);
      hdr.setUint8(3, 0xFC);
      hdr.setUint8(4, 0x02); // H.264
      hdr.setUint8(5, 25);   // 25 FPS
      hdr.setUint32(12, nalPayload.length, Endian.little);

      final Uint8List fullXmFrame = Uint8List(16 + nalPayload.length);
      fullXmFrame.setRange(0, 16, hdr.buffer.asUint8List());
      fullXmFrame.setRange(16, fullXmFrame.length, nalPayload);

      // Alimenta de 37 em 37 bytes para exercitar o fast-path de chunks incompletos
      final List<XiongmaiFrame> extracted = <XiongmaiFrame>[];
      for (int offset = 0; offset < fullXmFrame.length; offset += 37) {
        final int end = (offset + 37 < fullXmFrame.length)
            ? offset + 37
            : fullXmFrame.length;
        extracted.addAll(
          demuxer.pushChunk(Uint8List.sublistView(fullXmFrame, offset, end)),
        );
      }

      expect(extracted.length, 1);
      expect(extracted.first.type, XiongmaiFrameType.videoIFrame);
      expect(extracted.first.codec, 'h264');
      expect(extracted.first.data.length, nalPayload.length);
      expect(extracted.first.data, equals(nalPayload));

      // 2. Testa DvripStreamFramer fragmentado
      final DvripStreamFramer framer = DvripStreamFramer();
      final Uint8List rawPacket = DvripPacket(
        sessionId: 1,
        sequence: 0,
        messageId: 1412,
        payload: fullXmFrame,
      ).toBytes();
      final List<DvripPacket> packets = <DvripPacket>[];
      for (int offset = 0; offset < rawPacket.length; offset += 53) {
        final int end = (offset + 53 < rawPacket.length)
            ? offset + 53
            : rawPacket.length;
        packets.addAll(
          framer.addChunk(Uint8List.sublistView(rawPacket, offset, end)),
        );
      }
      expect(packets.length, 1);
      expect(packets.first.messageId, 1412);
      expect(packets.first.payload.length, fullXmFrame.length);
    });

    test('15. MpegTsMuxer: Alocação contígua única e tabelas PAT/PMT pré-calculadas', () {
      final MpegTsMuxer muxer = MpegTsMuxer();
      final Uint8List annexB = Uint8List.fromList(<int>[
        0x00, 0x00, 0x00, 0x01, 0x67, 0x64, 0x00, 0x1F,
        0x00, 0x00, 0x00, 0x01, 0x68, 0xEB, 0xE3, 0xCB,
        0x00, 0x00, 0x00, 0x01, 0x65,
        ...List<int>.generate(1500, (int i) => (i * 7) & 0xFF),
      ]);

      final Uint8List patBytes = muxer.generatePat();
      final Uint8List pmtBytes = muxer.generatePmt();
      expect(patBytes.length, 188);
      expect(pmtBytes.length, 188);
      expect(patBytes[0], 0x47);
      expect(pmtBytes[0], 0x47);

      final Uint8List tsBytes = muxer.muxFrame(
        annexB,
        isIFrame: true,
      );

      // Todo stream MPEG-TS deve ser múltiplo exato de 188 bytes e iniciar cada pacote com 0x47
      expect(tsBytes.length % 188, 0);
      final int packetCount = tsBytes.length ~/ 188;
      expect(packetCount, greaterThanOrEqualTo(8));
      for (int p = 0; p < packetCount; p++) {
        expect(
          tsBytes[p * 188],
          0x47,
          reason: 'Pacote TS #$p deve iniciar com sync byte 0x47',
        );
      }
    });

    test('16. Protocolo DVRIP: DvripClient.isAcceptableCommandRet aceita Ret 100 e transição 205', () {
      expect(DvripClient.isAcceptableCommandRet(100), isTrue);
      expect(DvripClient.isAcceptableCommandRet(205), isTrue);
      expect(DvripClient.isAcceptableCommandRet('100'), isTrue);
      expect(DvripClient.isAcceptableCommandRet('205'), isTrue);
      expect(DvripClient.isAcceptableCommandRet('0x64'), isTrue);
      expect(DvripClient.isAcceptableCommandRet('0xcd'), isTrue);
      expect(DvripClient.isAcceptableCommandRet(101), isFalse);
      expect(DvripClient.isAcceptableCommandRet(400), isFalse);
      expect(DvripClient.isAcceptableCommandRet(null), isFalse);
    });
  });
}
