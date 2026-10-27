import 'package:flutter/material.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../data/repositories/local_device_repository.dart';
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
