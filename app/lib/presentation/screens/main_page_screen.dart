import 'package:material_ui/material_ui.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../data/repositories/local_device_repository.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../widgets/update/app_update_flow.dart';
import 'album_screen.dart';
import 'device_list_screen.dart';
import 'settings_screen.dart';

/// Container principal do aplicativo replicando `MainPageActivity` (`activity_main.xml`)
/// diretamente em Modo Local (3 abas: Dispositivos, Álbum Local e Configurações/Sobre).
class MainPageScreen extends StatefulWidget {
  final LocalDeviceRepository repository;

  const MainPageScreen({super.key, required this.repository});

  @override
  State<MainPageScreen> createState() => _MainPageScreenState();
}

class _MainPageScreenState extends State<MainPageScreen> {
  int _currentIndex = 0;
  final GlobalKey<AlbumScreenState> _albumKey = GlobalKey<AlbumScreenState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleUpdateCheck());
  }

  /// Verifica novas versões alguns segundos após abrir, sem atrasar o início.
  Future<void> _scheduleUpdateCheck() async {
    try {
      final AppSettingsEntity settings = await widget.repository.loadSettings();
      if (!settings.autoCheckUpdates) {
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 4));
      if (!mounted) {
        return;
      }
      await AppUpdateFlow().checkOnStartup(context);
    } catch (_) {
      // Falhas na verificação nunca devem afetar o uso do aplicativo.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: <Widget>[
          DeviceListScreen(
            repository: widget.repository,
            onSnapshotsChanged: () => _albumKey.currentState?.reloadSnapshots(),
          ),
          AlbumScreen(
            key: _albumKey,
            repository: widget.repository,
          ),
          SettingsScreen(
            repository: widget.repository,
            onSnapshotsChanged: () => _albumKey.currentState?.reloadSnapshots(),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        backgroundColor: Colors.white,
        indicatorColor: XmeyeColors.primary.withValues(alpha: 0.16),
        onDestinationSelected: (int index) {
          setState(() => _currentIndex = index);
          if (index == 1) {
            _albumKey.currentState?.reloadSnapshots();
          }
        },
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.videocam_outlined),
            selectedIcon: Icon(Icons.videocam_rounded, color: XmeyeColors.primary),
            label: 'Dispositivos',
          ),
          NavigationDestination(
            icon: Icon(Icons.photo_outlined),
            selectedIcon: Icon(Icons.photo_rounded, color: XmeyeColors.primary),
            label: 'Álbum Local',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded, color: XmeyeColors.primary),
            label: 'Configurações',
          ),
        ],
      ),
    );
  }
}
