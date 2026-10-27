import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../data/repositories/local_device_repository.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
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

    if (!mounted) {
      return;
    }
    setState(() {
      _settings = s;
      _devices = devs;
      _snapshotsPath = dir.path;
      _snapshotCount = snapshots.length;
      _isLoading = false;
    });
  }

  void _openNvrSettings(DeviceEntity dev) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NvrSettingsScreen(
          device: dev,
          repository: widget.repository,
        ),
      ),
    ).then((_) => _loadAll());
  }

  Future<void> _updateSettings(AppSettingsEntity newSettings) async {
    setState(() => _settings = newSettings);
    await widget.repository.saveSettings(newSettings);
    if (mounted) {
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
                    children: const <Widget>[
                      Text(
                        'XMEye Local Pro',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: XmeyeColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Edição Clean-Room • Versão 1.0.0 (Release)',
                        style: TextStyle(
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

  Widget _buildCreatorCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: const <Widget>[
                Icon(Icons.person_pin, color: XmeyeColors.primary, size: 22),
                SizedBox(width: 8),
                Text(
                  'Sobre o Criador e o Projeto',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: XmeyeColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            _buildInfoRow(
              icon: Icons.code,
              label: 'Desenvolvedor:',
              value: 'Maxuel Aguiar',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.business,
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
            Row(
              children: const <Widget>[
                Icon(Icons.dns_rounded, color: XmeyeColors.primary, size: 22),
                SizedBox(width: 8),
                Text(
                  'Configurações Remotas do NVR (Hardware)',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: XmeyeColors.textPrimary,
                  ),
                ),
              ],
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
                  'Nenhum NVR adicionado ainda. Adicione um dispositivo na aba "Dispositivos".',
                  style: TextStyle(fontSize: 13, color: XmeyeColors.textSecondary),
                ),
              )
            else
              ..._devices.map((DeviceEntity dev) {
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.dvr, color: XmeyeColors.primary),
                  title: Text(
                    dev.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${dev.host}:${dev.tcpPort} • ${dev.channelCount} canais • ${dev.deviceType}',
                  ),
                  trailing: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    onPressed: () => _openNvrSettings(dev),
                    icon: const Icon(Icons.tune, size: 18),
                    label: const Text('Configurar NVR'),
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
            Row(
              children: const <Widget>[
                Icon(Icons.grid_view_rounded, color: XmeyeColors.primary, size: 22),
                SizedBox(width: 8),
                Text(
                  'Preferências de Monitoramento ao Vivo',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: XmeyeColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 8),

            // Mosaico Padrão
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.apps, color: XmeyeColors.textSecondary),
              title: const Text('Mosaico Padrão Inicial'),
              subtitle: const Text('Quantidade de telas na abertura do monitor'),
              trailing: DropdownButton<int>(
                value: _settings.defaultGridCount,
                underline: const SizedBox.shrink(),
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
            ),
            const Divider(height: 1),

            // Qualidade no Mosaico
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.speed, color: XmeyeColors.textSecondary),
              title: const Text('Qualidade no Mosaico'),
              subtitle: const Text('SD economiza banda e garante 15-25 FPS fluído'),
              trailing: DropdownButton<StreamQuality>(
                value: _settings.gridStreamQuality,
                underline: const SizedBox.shrink(),
                items: const <DropdownMenuItem<StreamQuality>>[
                  DropdownMenuItem<StreamQuality>(
                    value: StreamQuality.sdExtra,
                    child: Text('SD (Extra Stream)'),
                  ),
                  DropdownMenuItem<StreamQuality>(
                    value: StreamQuality.hdMain,
                    child: Text('HD (Main Stream)'),
                  ),
                ],
                onChanged: (StreamQuality? val) {
                  if (val != null) {
                    _updateSettings(_settings.copyWith(gridStreamQuality: val));
                  }
                },
              ),
            ),
            const Divider(height: 1),

            // Qualidade em Tela Individual
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.hd_outlined, color: XmeyeColors.textSecondary),
              title: const Text('Qualidade em Tela Única'),
              subtitle: const Text('Resolução aplicada ao focar uma única câmera'),
              trailing: DropdownButton<StreamQuality>(
                value: _settings.singleStreamQuality,
                underline: const SizedBox.shrink(),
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
            ),
            const Divider(height: 1),

            // Modo Câmera Dupla (Dual Lens)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.splitscreen_rounded, color: XmeyeColors.textSecondary),
              title: const Text('Câmeras de Lente Dupla'),
              subtitle: const Text('Disposição visual de sensores empilhados'),
              trailing: DropdownButton<DualLensMode>(
                value: _settings.dualLensMode,
                underline: const SizedBox.shrink(),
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
            ),
            const Divider(height: 1),

            // Áudio Automático ao Selecionar Canal
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(
                _settings.autoAudioOnSelect ? Icons.volume_up : Icons.volume_off,
                color: XmeyeColors.textSecondary,
              ),
              title: const Text('Áudio Automático'),
              subtitle: const Text(
                'Ativar microfone da câmera ao selecionar canal no monitor',
              ),
              value: _settings.autoAudioOnSelect,
              onChanged: (bool val) {
                _updateSettings(_settings.copyWith(autoAudioOnSelect: val));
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
            Row(
              children: const <Widget>[
                Icon(Icons.router_outlined, color: XmeyeColors.primary, size: 22),
                SizedBox(width: 8),
                Text(
                  'Comunicação & Protocolo DVRIP (Porta 34567)',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: XmeyeColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 8),

            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.timer_outlined, color: XmeyeColors.textSecondary),
              title: const Text('Timeout de Conexão TCP'),
              subtitle: const Text('Tempo limite para resposta do NVR/IPC'),
              trailing: DropdownButton<int>(
                value: _settings.dvripTimeoutSeconds,
                underline: const SizedBox.shrink(),
                items: const <DropdownMenuItem<int>>[
                  DropdownMenuItem<int>(value: 3, child: Text('3 Segundos')),
                  DropdownMenuItem<int>(value: 5, child: Text('5 Segundos (Padrão)')),
                  DropdownMenuItem<int>(value: 8, child: Text('8 Segundos')),
                  DropdownMenuItem<int>(value: 12, child: Text('12 Segundos')),
                ],
                onChanged: (int? val) {
                  if (val != null) {
                    _updateSettings(_settings.copyWith(dvripTimeoutSeconds: val));
                  }
                },
              ),
            ),
            const Divider(height: 1),

            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.favorite_border, color: XmeyeColors.textSecondary),
              title: const Text('Frequência de Heartbeat / KeepAlive'),
              subtitle: const Text('Mensagem de manutenção de sessão viva no NVR'),
              trailing: DropdownButton<int>(
                value: _settings.keepAliveSeconds,
                underline: const SizedBox.shrink(),
                items: const <DropdownMenuItem<int>>[
                  DropdownMenuItem<int>(value: 8, child: Text('A cada 8s')),
                  DropdownMenuItem<int>(value: 12, child: Text('A cada 12s (Padrão)')),
                  DropdownMenuItem<int>(value: 15, child: Text('A cada 15s')),
                  DropdownMenuItem<int>(value: 20, child: Text('A cada 20s')),
                ],
                onChanged: (int? val) {
                  if (val != null) {
                    _updateSettings(_settings.copyWith(keepAliveSeconds: val));
                  }
                },
              ),
            ),
            const Divider(height: 1),

            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.radar, color: XmeyeColors.textSecondary),
              title: const Text('Janela de Busca LAN (UDP 34569)'),
              subtitle: const Text('Tempo de escuta por respostas de broadcast'),
              trailing: DropdownButton<int>(
                value: _settings.lanDiscoveryTimeoutMs,
                underline: const SizedBox.shrink(),
                items: const <DropdownMenuItem<int>>[
                  DropdownMenuItem<int>(value: 1500, child: Text('1.5s (Rápido)')),
                  DropdownMenuItem<int>(value: 2200, child: Text('2.2s (Padrão)')),
                  DropdownMenuItem<int>(value: 3500, child: Text('3.5s (Amplo)')),
                  DropdownMenuItem<int>(value: 5000, child: Text('5.0s (Profundo)')),
                ],
                onChanged: (int? val) {
                  if (val != null) {
                    _updateSettings(_settings.copyWith(lanDiscoveryTimeoutMs: val));
                  }
                },
              ),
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
            Row(
              children: const <Widget>[
                Icon(Icons.photo_library_outlined, color: XmeyeColors.primary, size: 22),
                SizedBox(width: 8),
                Text(
                  'Armazenamento Local & Álbum de Capturas',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: XmeyeColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),

            _buildInfoRow(
              icon: Icons.folder_open,
              label: 'Pasta das Fotos:',
              value: _snapshotsPath,
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.image,
              label: 'Fotos Salvas:',
              value: '$_snapshotCount capturas armazenadas',
            ),
            const SizedBox(height: 14),

            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openSnapshotsFolder,
                    icon: Icon(
                      Platform.isWindows ? Icons.folder_open : Icons.copy,
                      size: 18,
                    ),
                    label: Text(
                      Platform.isWindows ? 'Abrir no Explorador' : 'Copiar Caminho',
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
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Limpar Fotos'),
                  ),
                ),
              ],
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
            Row(
              children: const <Widget>[
                Icon(Icons.memory, color: XmeyeColors.primary, size: 22),
                SizedBox(width: 8),
                Text(
                  'Especificações Técnicas da Plataforma',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: XmeyeColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),

            _buildInfoRow(
              icon: Icons.tv,
              label: 'Motor de Vídeo:',
              value: 'MediaKit v1.2.6 (libmpv / FFmpeg acelerado por GPU)',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.alt_route,
              label: 'Pipeline Demuxer:',
              value: 'XiongmaiDemuxer (Annex-B H.264/HEVC) + MpegTsMuxer',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.aspect_ratio,
              label: 'Surveillance Ratio:',
              value: '16:9 Inviolável (BoxFit.contain, sem distorção óptica)',
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              icon: Icons.laptop_windows,
              label: 'Persistência Win32:',
              value: 'Registro HKCU\\Software\\XmeyeLocalPro\\Window (X, Y, W, H)',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 16, color: XmeyeColors.textSecondary),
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
    );
  }
}

