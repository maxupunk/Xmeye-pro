import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../data/repositories/local_device_repository.dart';
import '../../data/update/github_release_service.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
import '../widgets/device_kind_icon.dart';
import '../widgets/update/app_update_flow.dart';
import 'nvr_settings_screen.dart';

/// Tela completa de Configurações, Informações do Programa e Dados do Criador.
class SettingsScreen extends StatefulWidget {
  final LocalDeviceRepository repository;
  final VoidCallback? onSnapshotsChanged;

  const SettingsScreen({
    super.key,
    required this.repository,
    this.onSnapshotsChanged,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettingsEntity _settings = const AppSettingsEntity();
  List<DeviceEntity> _devices = <DeviceEntity>[];
  bool _isLoading = true;
  String _snapshotsPath = '';
  int _snapshotCount = 0;
  String _appVersion = '';
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() => _isLoading = true);
    final AppSettingsEntity s = await widget.repository.loadSettings();
    final Directory dir = await widget.repository.getSnapshotsDirectory();
    final List<File> snapshots = await widget.repository.listSnapshots();
    final List<DeviceEntity> devs = await widget.repository.loadDevices();
    final String version =
        (await GithubReleaseService().currentVersion())?.toString() ?? '';

    if (!mounted) {
      return;
    }
    setState(() {
      _settings = s;
      _devices = devs;
      _snapshotsPath = dir.path;
      _snapshotCount = snapshots.length;
      _appVersion = version;
      _isLoading = false;
    });
  }

  void _openNvrSettings(DeviceEntity dev) {
    NvrSettingsScreen.openDevice(
      context,
      device: dev,
      repository: widget.repository,
    ).then((_) => _loadAll());
  }

  Future<void> _updateSettings(AppSettingsEntity newSettings) async {
    setState(() => _settings = newSettings);
    await widget.repository.saveSettings(newSettings);
    if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Configuração salva com sucesso!'),
          duration: Duration(seconds: 2),
          backgroundColor: XmeyeColors.primary,
        ),
      );
    }
  }

  Future<void> _openSnapshotsFolder() async {
    if (Platform.isWindows) {
      try {
        await Process.run('explorer.exe', <String>[_snapshotsPath]);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao abrir pasta: $e')),
          );
        }
      }
    } else {
      Clipboard.setData(ClipboardData(text: _snapshotsPath));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Caminho copiado para a Área de Transferência.'),
          ),
        );
      }
    }
  }

  Future<void> _confirmClearSnapshots() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Limpar Álbum de Fotos?'),
        content: Text(
          'Deseja apagar todas as $_snapshotCount fotos capturadas do álbum local? Esta ação não pode ser desfeita.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: XmeyeColors.recordRed,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Apagar Fotos'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final int count = await widget.repository.clearSnapshots();
      widget.onSnapshotsChanged?.call();
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$count foto(s) removida(s) com sucesso.'),
            backgroundColor: XmeyeColors.primary,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Configurações & Sobre'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              children: <Widget>[
                _buildAppHeaderCard(),
                const SizedBox(height: 12),
                _buildCreatorCard(),
                const SizedBox(height: 12),
                _buildUpdatesCard(),
                const SizedBox(height: 12),
                _buildNvrDevicesSection(),
                const SizedBox(height: 12),
                _buildMonitorPreferencesCard(),
                const SizedBox(height: 12),
                _buildNetworkPreferencesCard(),
                const SizedBox(height: 12),
                _buildStoragePreferencesCard(),
                const SizedBox(height: 12),
                _buildTechnicalSpecsCard(),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _buildAppHeaderCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset(
                    'assets/images/app_icon.png',
                    width: 54,
                    height: 54,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: XmeyeColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.videocam_outlined,
                        color: XmeyeColors.primary,
                        size: 30,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'XMEye Local Pro',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: XmeyeColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _appVersion.isEmpty
                            ? 'Edição Clean-Room'
                            : 'Edição Clean-Room • Versão $_appVersion',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: XmeyeColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: XmeyeColors.onlineGreen.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: XmeyeColors.onlineGreen.withValues(alpha: 0.3),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: const <Widget>[
                  Icon(
                    Icons.lock_outline,
                    color: Color(0xFF2B8A3E),
                    size: 16,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Modo 100% Local (LAN) • Sem Nuvem P2P • Sem Telemetria • Zero Anúncios',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF2B8A3E),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _checkUpdatesNow() async {
    setState(() => _checkingUpdate = true);
    try {
      await AppUpdateFlow().checkManually(context);
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  Widget _buildUpdatesCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildCardHeader(Icons.system_update_rounded, 'Atualizações'),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 6),
            _buildSettingSwitchItem(
              icon: Icons.update_rounded,
              title: 'Verificar automaticamente',
              subtitle:
                  'Consulta o GitHub ao abrir o app (somente leitura, sem enviar dados).',
              value: _settings.autoCheckUpdates,
              onChanged: (bool val) {
                _updateSettings(_settings.copyWith(autoCheckUpdates: val));
              },
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _appVersion.isEmpty
                        ? 'Versão instalada: desconhecida'
                        : 'Versão instalada: $_appVersion',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: XmeyeColors.textSecondary,
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: _checkingUpdate ? null : _checkUpdatesNow,
                  icon: _checkingUpdate
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Verificar agora'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCreatorCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildCardHeader(
              Icons.person_pin_rounded,
              'Sobre o Criador e o Projeto',
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            _buildInfoRow(
              icon: Icons.code_rounded,
              label: 'Desenvolvedor:',
              value: 'Maxuel Aguiar',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.business_rounded,
              label: 'Organização:',
              value: 'Master Sistemas',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.email_outlined,
              label: 'E-mail de Contato:',
              value: 'maxupunk@yahoo.com.br',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.verified_user_outlined,
              label: 'Licença do Software:',
              value: 'Código Aberto (Open Source / MIT)',
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: XmeyeColors.background,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Criado para garantir privacidade total, autonomia e controle irrestrito a usuários de sistemas CFTV Xiongmai/Sofia, eliminando dependência de servidores estrangeiros, mensalidades e popups intrusivos.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: XmeyeColors.textSecondary,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNvrDevicesSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildCardHeader(
              Icons.dns_rounded,
              'Configurações Remotas dos Dispositivos (Hardware)',
            ),
            const SizedBox(height: 8),
            const Text(
              'Gerencie diretamente as definições internas do gravador (Codificação de Vídeo, Detecção de Movimento, Gravação em HD, Formatação de Disco, Sincronização de Relógio e Rede IP).',
              style: TextStyle(fontSize: 12.5, color: XmeyeColors.textSecondary),
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 8),
            if (_devices.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Nenhum gravador ou câmera adicionado ainda. Adicione um dispositivo na aba "Dispositivos".',
                  style: TextStyle(fontSize: 13, color: XmeyeColors.textSecondary),
                ),
              )
            else
              ..._devices.map((DeviceEntity dev) {
                return Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: XmeyeColors.background,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300, width: 0.8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: XmeyeColors.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              dev.kind.icon,
                              color: XmeyeColors.primary,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  dev.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: XmeyeColors.textPrimary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  <String>[
                                    dev.kind.label,
                                    if (dev.kind.isRecorder)
                                      formatChannelCount(dev.channelCount),
                                    '${dev.host}:${dev.tcpPort}',
                                  ].join('  •  '),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: XmeyeColors.textSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: XmeyeColors.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () => _openNvrSettings(dev),
                          icon: const Icon(Icons.tune_rounded, size: 18),
                          label: Text(
                            dev.kind.isRecorder
                                ? 'Configurar Hardware do ${dev.kind.label}'
                                : 'Configurar Hardware da Câmera',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildMonitorPreferencesCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildCardHeader(
              Icons.grid_view_rounded,
              'Preferências de Monitoramento ao Vivo',
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 4),

            _buildSettingDropdownItem<int>(
              icon: Icons.apps_rounded,
              title: 'Mosaico Padrão Inicial',
              subtitle: 'Quantidade de telas na abertura do monitor',
              value: _settings.defaultGridCount,
              items: const <DropdownMenuItem<int>>[
                DropdownMenuItem<int>(value: 1, child: Text('1 Tela')),
                DropdownMenuItem<int>(value: 4, child: Text('4 Telas (Recomendado)')),
                DropdownMenuItem<int>(value: 9, child: Text('9 Telas')),
                DropdownMenuItem<int>(value: 16, child: Text('16 Telas')),
              ],
              onChanged: (int? val) {
                if (val != null) {
                  _updateSettings(_settings.copyWith(defaultGridCount: val));
                }
              },
            ),
            const Divider(height: 1),

            _buildSettingDropdownItem<StreamQuality>(
              icon: Icons.speed_rounded,
              title: 'Qualidade no Mosaico',
              subtitle: 'SD economiza banda e garante 15-25 FPS fluído',
              value: _settings.gridStreamQuality,
              items: const <DropdownMenuItem<StreamQuality>>[
                DropdownMenuItem<StreamQuality>(
                  value: StreamQuality.sdExtra,
                  child: Text('SD (Extra Stream / Baixa Banda)'),
                ),
                DropdownMenuItem<StreamQuality>(
                  value: StreamQuality.hdMain,
                  child: Text('HD (Main Stream / Alta Resolução)'),
                ),
              ],
              onChanged: (StreamQuality? val) {
                if (val != null) {
                  _updateSettings(_settings.copyWith(gridStreamQuality: val));
                }
              },
            ),
            const Divider(height: 1),

            _buildSettingDropdownItem<StreamQuality>(
              icon: Icons.hd_outlined,
              title: 'Qualidade em Tela Única',
              subtitle: 'Resolução aplicada ao focar uma única câmera',
              value: _settings.singleStreamQuality,
              items: const <DropdownMenuItem<StreamQuality>>[
                DropdownMenuItem<StreamQuality>(
                  value: StreamQuality.hdMain,
                  child: Text('HD (Alta Resolução)'),
                ),
                DropdownMenuItem<StreamQuality>(
                  value: StreamQuality.sdExtra,
                  child: Text('SD (Baixo Tráfego)'),
                ),
              ],
              onChanged: (StreamQuality? val) {
                if (val != null) {
                  _updateSettings(
                    _settings.copyWith(singleStreamQuality: val),
                  );
                }
              },
            ),
            const Divider(height: 1),

            _buildSettingDropdownItem<DualLensMode>(
              icon: Icons.splitscreen_rounded,
              title: 'Câmeras de Lente Dupla',
              subtitle: 'Disposição visual de sensores ópticos empilhados',
              value: _settings.dualLensMode,
              items: DualLensMode.values.map((DualLensMode m) {
                return DropdownMenuItem<DualLensMode>(
                  value: m,
                  child: Text(m.label),
                );
              }).toList(),
              onChanged: (DualLensMode? val) {
                if (val != null) {
                  _updateSettings(_settings.copyWith(dualLensMode: val));
                }
              },
            ),
            const Divider(height: 1),

            _buildSettingSwitchItem(
              icon: _settings.autoAudioOnSelect
                  ? Icons.volume_up_rounded
                  : Icons.volume_off_rounded,
              title: 'Áudio Automático',
              subtitle: 'Ativar microfone da câmera ao selecionar canal no monitor',
              value: _settings.autoAudioOnSelect,
              onChanged: (bool val) {
                _updateSettings(_settings.copyWith(autoAudioOnSelect: val));
              },
            ),
            const Divider(height: 1),

            _buildSettingDropdownItem<PlaybackZoomOption>(
              icon: Icons.zoom_in_map_rounded,
              title: 'Zoom Inicial da Linha do Tempo (Gravações)',
              subtitle: 'Escala padrão ao abrir a tela de Reprodução Remota',
              value: _settings.defaultPlaybackZoom,
              items: PlaybackZoomOption.values.map((PlaybackZoomOption z) {
                return DropdownMenuItem<PlaybackZoomOption>(
                  value: z,
                  child: Text('Janela de ${z.label}'),
                );
              }).toList(),
              onChanged: (PlaybackZoomOption? val) {
                if (val != null) {
                  _updateSettings(_settings.copyWith(defaultPlaybackZoom: val));
                }
              },
            ),
            const Divider(height: 1),

            _buildSettingDropdownItem<int>(
              icon: Icons.filter_alt_outlined,
              title: 'Filtro Inicial de Eventos (Gravações)',
              subtitle: 'Tipo de gravação exibida por padrão na Reprodução Remota',
              value: _settings.defaultPlaybackFilter,
              items: const <DropdownMenuItem<int>>[
                DropdownMenuItem<int>(value: 0, child: Text('Todos os Eventos')),
                DropdownMenuItem<int>(value: 1, child: Text('Somente Movimento')),
                DropdownMenuItem<int>(value: 2, child: Text('Somente Contínuo')),
              ],
              onChanged: (int? val) {
                if (val != null) {
                  _updateSettings(
                    _settings.copyWith(defaultPlaybackFilter: val),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNetworkPreferencesCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildCardHeader(
              Icons.router_outlined,
              'Comunicação & Protocolo DVRIP (Porta 34567)',
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 4),

            _buildSettingDropdownItem<int>(
              icon: Icons.timer_outlined,
              title: 'Timeout de Conexão TCP',
              subtitle: 'Tempo limite para resposta do NVR/IPC',
              value: _settings.dvripTimeoutSeconds,
              items: const <DropdownMenuItem<int>>[
                DropdownMenuItem<int>(value: 3, child: Text('3 Segundos (Redes Rápidas)')),
                DropdownMenuItem<int>(value: 5, child: Text('5 Segundos (Padrão Recomendado)')),
                DropdownMenuItem<int>(value: 8, child: Text('8 Segundos (Redes Instáveis)')),
                DropdownMenuItem<int>(value: 12, child: Text('12 Segundos (Longo)')),
              ],
              onChanged: (int? val) {
                if (val != null) {
                  _updateSettings(_settings.copyWith(dvripTimeoutSeconds: val));
                }
              },
            ),
            const Divider(height: 1),

            _buildSettingDropdownItem<int>(
              icon: Icons.favorite_border_rounded,
              title: 'Frequência de Heartbeat / KeepAlive',
              subtitle: 'Mensagem de manutenção de sessão viva no NVR',
              value: _settings.keepAliveSeconds,
              items: const <DropdownMenuItem<int>>[
                DropdownMenuItem<int>(value: 8, child: Text('A cada 8 segundos')),
                DropdownMenuItem<int>(value: 12, child: Text('A cada 12 segundos (Padrão)')),
                DropdownMenuItem<int>(value: 15, child: Text('A cada 15 segundos')),
                DropdownMenuItem<int>(value: 20, child: Text('A cada 20 segundos')),
              ],
              onChanged: (int? val) {
                if (val != null) {
                  _updateSettings(_settings.copyWith(keepAliveSeconds: val));
                }
              },
            ),
            const Divider(height: 1),

            _buildSettingDropdownItem<int>(
              icon: Icons.radar_rounded,
              title: 'Janela de Busca LAN (UDP 34569)',
              subtitle: 'Tempo de escuta por respostas de broadcast',
              value: _settings.lanDiscoveryTimeoutMs,
              items: const <DropdownMenuItem<int>>[
                DropdownMenuItem<int>(value: 1500, child: Text('1.5s (Rápido)')),
                DropdownMenuItem<int>(value: 2200, child: Text('2.2s (Padrão Recomendado)')),
                DropdownMenuItem<int>(value: 3500, child: Text('3.5s (Amplo)')),
                DropdownMenuItem<int>(value: 5000, child: Text('5.0s (Profundo)')),
              ],
              onChanged: (int? val) {
                if (val != null) {
                  _updateSettings(_settings.copyWith(lanDiscoveryTimeoutMs: val));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStoragePreferencesCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildCardHeader(
              Icons.photo_library_outlined,
              'Armazenamento Local & Álbum de Capturas',
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),

            _buildInfoRow(
              icon: Icons.folder_open_rounded,
              label: 'Pasta das Fotos:',
              value: _snapshotsPath,
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.image_outlined,
              label: 'Fotos Salvas:',
              value: '$_snapshotCount capturas armazenadas',
            ),
            const SizedBox(height: 14),

            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final bool isNarrow = constraints.maxWidth < 360;
                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: _openSnapshotsFolder,
                        icon: Icon(
                          Platform.isWindows ? Icons.folder_open_rounded : Icons.copy_rounded,
                          size: 18,
                        ),
                        label: Text(
                          Platform.isWindows ? 'Abrir no Explorador' : 'Copiar Caminho',
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: XmeyeColors.recordRed,
                          side: const BorderSide(color: XmeyeColors.recordRed),
                        ),
                        onPressed: _snapshotCount > 0 ? _confirmClearSnapshots : null,
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        label: const Text('Limpar Fotos'),
                      ),
                    ],
                  );
                }
                return Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _openSnapshotsFolder,
                        icon: Icon(
                          Platform.isWindows ? Icons.folder_open_rounded : Icons.copy_rounded,
                          size: 18,
                        ),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            Platform.isWindows ? 'Abrir no Explorador' : 'Copiar Caminho',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: XmeyeColors.recordRed,
                          side: const BorderSide(color: XmeyeColors.recordRed),
                        ),
                        onPressed: _snapshotCount > 0 ? _confirmClearSnapshots : null,
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Limpar Fotos'),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTechnicalSpecsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildCardHeader(
              Icons.memory_rounded,
              'Especificações Técnicas da Plataforma',
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),

            _buildInfoRow(
              icon: Icons.tv_rounded,
              label: 'Motor de Vídeo:',
              value: 'MediaKit v1.2.6 (libmpv / FFmpeg acelerado por GPU)',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.alt_route_rounded,
              label: 'Pipeline Demuxer:',
              value: 'XiongmaiDemuxer (Annex-B H.264/HEVC) + MpegTsMuxer',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.aspect_ratio_rounded,
              label: 'Surveillance Ratio:',
              value: '16:9 Inviolável (BoxFit.contain, sem distorção óptica)',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.laptop_windows_rounded,
              label: 'Persistência Win32:',
              value: 'Registro HKCU\\Software\\XmeyeLocalPro\\Window (X, Y, W, H)',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCardHeader(IconData icon, String title) {
    return Row(
      children: <Widget>[
        Icon(icon, color: XmeyeColors.primary, size: 22),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: XmeyeColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSettingDropdownItem<T>({
    required IconData icon,
    required String title,
    required String subtitle,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: XmeyeColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 18, color: XmeyeColors.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: XmeyeColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: XmeyeColors.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            decoration: BoxDecoration(
              color: XmeyeColors.background,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.grey.shade300, width: 0.8),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                value: value,
                isExpanded: true,
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: XmeyeColors.textSecondary,
                ),
                items: items,
                onChanged: onChanged,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: XmeyeColors.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingSwitchItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: XmeyeColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 18, color: XmeyeColors.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: XmeyeColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: XmeyeColors.textSecondary,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch(
            value: value,
            activeThumbColor: XmeyeColors.primary,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 16, color: XmeyeColors.textSecondary),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: XmeyeColors.textPrimary,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12,
                color: XmeyeColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

