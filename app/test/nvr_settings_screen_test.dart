import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xmeye_local_pro/data/repositories/local_device_repository.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';
import 'package:xmeye_local_pro/presentation/screens/nvr_settings_screen.dart';

/// Regressão: a tela abria cinza (LateInitializationError no initState) ao
/// tocar na engrenagem de uma câmera ou em "Config DVR".
void main() {
  // Porta fechada no loopback: a conexão é recusada na hora, sem rede real.
  const DeviceEntity nvr = DeviceEntity(
    id: 'n',
    name: 'NVR-Teste',
    host: '127.0.0.1',
    tcpPort: 1,
    deviceType: 'DVR',
    channelCount: 8,
  );

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<void> openAndSettle(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(MaterialApp(home: screen));
    expect(tester.takeException(), isNull);
    // Deixa a tentativa de conexão falhar fora do relógio simulado.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(AppBar), findsOneWidget);
    // Esgota o timeout de conexão (6 s) para não deixar timers pendentes.
    await tester.pump(const Duration(seconds: 7));
    expect(tester.takeException(), isNull);
  }

  testWidgets('engrenagem da câmera abre o escopo do canal sem erro', (
    WidgetTester tester,
  ) async {
    await openAndSettle(
      tester,
      NvrSettingsScreen(
        device: nvr,
        repository: LocalDeviceRepository(),
        cameraChannel: 3,
      ),
    );
    // Sem conexão a tela mostra o erro com opção de tentar de novo, e o
    // AppBar (com botão voltar) continua visível.
    expect(find.textContaining('NVR-Teste'), findsWidgets);
  });

  testWidgets('menu do dispositivo (Config DVR) abre sem erro', (
    WidgetTester tester,
  ) async {
    await openAndSettle(
      tester,
      NvrSettingsScreen(device: nvr, repository: LocalDeviceRepository()),
    );
  });
}
