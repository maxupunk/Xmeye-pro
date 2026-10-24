import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'core/theme/xmeye_theme.dart';
import 'data/repositories/local_device_repository.dart';
import 'presentation/screens/main_page_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  final LocalDeviceRepository repository = LocalDeviceRepository();
  runApp(XmeyeLocalProApp(repository: repository));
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
      theme: XmeyeTheme.lightTheme,
      home: MainPageScreen(repository: repository),
    );
  }
}
