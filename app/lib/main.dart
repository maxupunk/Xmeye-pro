import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'core/theme/xmeye_theme.dart';
import 'data/repositories/local_device_repository.dart';
import 'presentation/screens/main_page_screen.dart';
import 'presentation/widgets/build_error_fallback.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  BuildErrorFallback.install();

  final LocalDeviceRepository repository = LocalDeviceRepository();
  runApp(XmeyeLocalProApp(repository: repository));
}

/// Permite rolagem interativa com arrasto de mouse, trackpad e toque no Desktop e Mobile
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => <PointerDeviceKind>{
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

class XmeyeLocalProApp extends StatelessWidget {
  final LocalDeviceRepository repository;

  const XmeyeLocalProApp({
    super.key,
    required this.repository,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'XMEye Local Pro',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const AppScrollBehavior(),
      theme: XmeyeTheme.lightTheme,
      home: MainPageScreen(repository: repository),
    );
  }
}
