import 'package:flutter/material.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../data/repositories/local_device_repository.dart';
import 'album_screen.dart';
import 'device_list_screen.dart';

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
          _buildSettingsTab(),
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
            icon: Icon(Icons.dns_outlined),
            selectedIcon: Icon(Icons.dns, color: XmeyeColors.primary),
            label: 'Dispositivos',
          ),
          NavigationDestination(
            icon: Icon(Icons.photo_library_outlined),
            selectedIcon: Icon(Icons.photo_library, color: XmeyeColors.primary),
            label: 'Álbum Local',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune, color: XmeyeColors.primary),
            label: 'Configurações',
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTab() {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Configurações Locais & Diagnóstico'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: XmeyeColors.primary,
                foregroundColor: Colors.white,
                child: Icon(Icons.shield_outlined),
              ),
              title: const Text(
                'XMEye Local Pro — Edição Clean-Room',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Modo 100% Local (LAN) • Sem Nuvem • Sem Popups de Termos • Zero Anúncios/Telemetria',
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: const <Widget>[
                ListTile(
                  leading: Icon(Icons.cable, color: XmeyeColors.primary),
                  title: Text('Protocolo de Controle e Descoberta'),
                  subtitle: Text(
                    'Xiongmai DVRIP Nativo (TCP 34567 / UDP Broadcast 34569) + Hash Sofia MD5',
                  ),
                ),
                Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.speed, color: XmeyeColors.primary),
                  title: Text('Motor de Vídeo de Alta Performance'),
                  subtitle: Text(
                    'MediaKit (FFmpeg / libmpv com aceleração de hardware) via RTSP 554 (Live) e Proxy H.264 Annex-B (Playback)',
                  ),
                ),
                Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.touch_app, color: XmeyeColors.primary),
                  title: Text('Atalhos de Usabilidade no Monitor'),
                  subtitle: Text(
                    '• Toque simples: seleciona o canal ativo (borda azul)\n'
                    '• Duplo toque: maximiza o canal em Tela Única ou retorna ao mosaico\n'
                    '• Botão HD/SD: alterna entre Main Stream (0) e Extra Stream (1)',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
