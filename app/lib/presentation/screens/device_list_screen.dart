import 'package:material_ui/material_ui.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';
import '../widgets/device_kind_icon.dart';
import 'add_device_screen.dart';
import 'monitor_screen.dart';
import 'nvr_settings_screen.dart';
import 'playback_screen.dart';

/// Tela principal de lista de dispositivos locais replicando `DeviceListFragment`
/// (`res/layout/fragment_device_list.xml`).
class DeviceListScreen extends StatefulWidget {
  final IDeviceRepository repository;
  final VoidCallback? onSnapshotsChanged;

  const DeviceListScreen({
    super.key,
    required this.repository,
    this.onSnapshotsChanged,
  });

  @override
  State<DeviceListScreen> createState() => _DeviceListScreenState();
}

class _DeviceListScreenState extends State<DeviceListScreen> {
  List<DeviceEntity> _devices = <DeviceEntity>[];
  AppSettingsEntity _settings = const AppSettingsEntity();
  final Set<String> _expandedDeviceIds = <String>{};
  final Map<String, String> _deviceErrors = <String, String>{};
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isLoading = true;
  bool _isRefreshingStatus = false;

  @override
  void initState() {
    super.initState();
    _loadSavedDevices();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedDevices() async {
    setState(() => _isLoading = true);
    final List<Object> results = await Future.wait<Object>(<Future<Object>>[
      widget.repository.loadDevices(),
      widget.repository.loadSettings(),
    ]);
    if (!mounted) {
      return;
    }
    final List<DeviceEntity> list = results[0] as List<DeviceEntity>;
    final AppSettingsEntity settings = results[1] as AppSettingsEntity;
    setState(() {
      _devices = list;
      _settings = settings;
      for (final DeviceEntity d in list) {
        _expandedDeviceIds.add(d.id);
      }
      _isLoading = false;
    });
    if (list.isNotEmpty) {
      _refreshOnlineStatuses();
    }
  }

  Future<void> _refreshOnlineStatuses() async {
    if (_isRefreshingStatus || _devices.isEmpty) {
      return;
    }
    setState(() => _isRefreshingStatus = true);

    final AppSettingsEntity settings = await widget.repository.loadSettings();
    if (!mounted) {
      return;
    }
    _settings = settings;

    final Duration timeout = Duration(
      seconds: settings.dvripTimeoutSeconds.clamp(2, 30),
    );
    final Duration keepAlive = Duration(
      seconds: settings.keepAliveSeconds.clamp(5, 120),
    );

    final List<DeviceEntity> snapshot = List<DeviceEntity>.from(_devices);
    await Future.wait<void>(
      snapshot.map((DeviceEntity d) async {
        final DvripClient client = DvripClient(
          host: d.host,
          port: d.tcpPort,
          timeout: timeout,
          keepAliveInterval: keepAlive,
        );
        final Result<DvripSessionInfo> res = await client.loginAndFetchInfo(
          username: d.username,
          password: d.password,
        );
        await client.close();

        if (!mounted) {
          return;
        }

        final int idx = _devices.indexWhere(
          (DeviceEntity item) => item.id == d.id,
        );
        if (idx < 0) {
          return;
        }
        final DeviceEntity current = _devices[idx];

        if (res is Success<DvripSessionInfo>) {
          final DvripSessionInfo info = res.value;
          final DeviceEntity updated = current.copyWith(
            isOnline: true,
            channelCount: info.channelCount,
            channels: current.mergeRemoteChannels(
              info.channels,
              remoteChannelCount: info.channelCount,
            ),
            serialNumber: info.serialNumber.isNotEmpty
                ? info.serialNumber
                : current.serialNumber,
            deviceType: info.deviceType,
          );
          await widget.repository.saveDevice(updated);
          if (!mounted) {
            return;
          }
          setState(() {
            _deviceErrors.remove(current.id);
            final int targetIdx = _devices.indexWhere(
              (DeviceEntity item) => item.id == current.id,
            );
            if (targetIdx >= 0) {
              _devices[targetIdx] = updated;
            }
          });
        } else if (res is Failure<DvripSessionInfo>) {
          setState(() {
            _deviceErrors[current.id] = res.message;
            final int targetIdx = _devices.indexWhere(
              (DeviceEntity item) => item.id == current.id,
            );
            if (targetIdx >= 0) {
              _devices[targetIdx] = current.copyWith(isOnline: false);
            }
          });
        }
      }),
    );

    if (mounted) {
      setState(() => _isRefreshingStatus = false);
    }
  }

  Future<void> _openAddOrEditDevice([DeviceEntity? existing]) async {
    final DeviceEntity? result = await Navigator.of(context).push<DeviceEntity>(
      MaterialPageRoute<DeviceEntity>(
        builder: (_) => AddDeviceScreen(
          existingDevice: existing,
          repository: widget.repository,
        ),
      ),
    );
    if (result != null) {
      await widget.repository.saveDevice(result);
      await _loadSavedDevices();
    }
  }

  Future<void> _confirmDeleteDevice(DeviceEntity device) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Remover Dispositivo'),
        content: Text(
          'Deseja remover "${device.name}" (${device.host}) da lista local?',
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
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.repository.deleteDevice(device.id);
      await _loadSavedDevices();
    }
  }

  void _openMonitor(
    DeviceEntity device, {
    int initialChannel = 0,
    int? initialGridCount,
  }) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => MonitorScreen(
              device: device,
              repository: widget.repository,
              initialChannelIndex: initialChannel,
              initialGridCount: initialGridCount,
            ),
          ),
        )
        .then((_) {
          widget.onSnapshotsChanged?.call();
          _loadSavedDevices();
        });
  }

  void _openPlayback(DeviceEntity device, {int initialChannel = 0}) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => PlaybackScreen(
              device: device,
              initialChannelIndex: initialChannel,
              repository: widget.repository,
              onSnapshotsChanged: widget.onSnapshotsChanged,
            ),
          ),
        )
        .then((_) => widget.onSnapshotsChanged?.call());
  }

  Future<void> _toggleChannelDualLens(
    DeviceEntity device,
    ChannelEntity channel,
  ) async {
    final List<ChannelEntity> updatedChannels = device.effectiveChannels.map((
      ChannelEntity c,
    ) {
      if (c.index == channel.index) {
        return c.copyWith(isDualLens: !c.isDualLens);
      }
      return c;
    }).toList();
    final DeviceEntity updated = device.copyWith(channels: updatedChannels);
    await widget.repository.saveDevice(updated);
    await _loadSavedDevices();
  }

  Future<void> _openDeviceSettings(DeviceEntity device) async {
    await NvrSettingsScreen.openDevice(
      context,
      device: device,
      repository: widget.repository,
    );
    await _loadSavedDevices();
  }

  /// Engrenagem do canal: configurações da câmera daquele canal (e não do
  /// gravador inteiro).
  Future<void> _openCameraSettings(DeviceEntity device, int channel) async {
    await NvrSettingsScreen.openCamera(
      context,
      device: device,
      repository: widget.repository,
      channel: channel,
    );
    await _loadSavedDevices();
  }

  @override
  Widget build(BuildContext context) {
    final List<DeviceEntity> filtered = _devices.where((DeviceEntity d) {
      if (_searchQuery.trim().isEmpty) {
        return true;
      }
      final String q = _searchQuery.toLowerCase();
      return d.name.toLowerCase().contains(q) ||
          d.host.toLowerCase().contains(q) ||
          d.serialNumber.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.asset(
                'assets/images/app_icon.png',
                width: 24,
                height: 24,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.videocam_outlined,
                  color: XmeyeColors.primary,
                  size: 22,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Text('Dispositivos Locais'),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Atualizar Status na Rede Local',
            onPressed: _isRefreshingStatus ? null : _refreshOnlineStatuses,
            icon: _isRefreshingStatus
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
          ),
          IconButton(
            tooltip: 'Adicionar Dispositivo (+)',
            onPressed: () => _openAddOrEditDevice(),
            icon: const Icon(
              Icons.add_circle_outline_rounded,
              color: XmeyeColors.primary,
              size: 26,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: <Widget>[
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (String v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                hintText: 'Filtrar dispositivo por nome, IP ou serial...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Limpar busca',
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                isDense: true,
                filled: true,
                fillColor: XmeyeColors.background,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                ? _buildEmptyState()
                : RefreshIndicator(
                    onRefresh: _refreshOnlineStatuses,
                    color: XmeyeColors.primary,
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(top: 6, bottom: 24),
                      itemCount: filtered.length,
                      itemBuilder: (BuildContext context, int index) {
                        return _buildDeviceCard(filtered[index]);
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: XmeyeColors.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.dvr,
                size: 44,
                color: XmeyeColors.primary,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Nenhum NVR ou Câmera Local Adicionado',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: XmeyeColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Acesso direto via rede local sem nuvem, sem anúncios e sem popups.\n'
              'Adicione pelo endereço IP (ex: 10.0.0.10) ou use a busca automática LAN.',
              textAlign: TextAlign.center,
              style: TextStyle(color: XmeyeColors.textSecondary),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () => _openAddOrEditDevice(),
              icon: const Icon(Icons.add),
              label: const Text('Adicionar Dispositivo Local'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceCard(DeviceEntity device) {
    final bool isExpanded = _expandedDeviceIds.contains(device.id);
    final List<ChannelEntity> channels = device.effectiveChannels;
    final String? errorMsg = _deviceErrors[device.id];
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final DeviceKind kind = device.kind;

    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => _openMonitor(
              device,
              initialChannel: 0,
              initialGridCount: device.isMultiChannel
                  ? _settings.defaultGridCount
                  : 1,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: device.isOnline
                          ? XmeyeColors.primary.withValues(alpha: 0.12)
                          : Colors.grey.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      kind.icon,
                      color: device.isOnline
                          ? XmeyeColors.primary
                          : XmeyeColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                device.name,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: XmeyeColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _buildStatusBadge(
                              device,
                              hasError: errorMsg != null,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          <String>[
                            kind.label,
                            if (kind.isRecorder)
                              formatChannelCount(device.channelCount),
                            '${device.host}:${device.tcpPort}',
                            'Usuário: ${device.username}',
                          ].join('  •  '),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: XmeyeColors.textSecondary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (errorMsg != null) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            errorMsg,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: XmeyeColors.recordRed,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: isExpanded
                        ? (kind.isRecorder ? 'Recolher Canais' : 'Recolher')
                        : (kind.isRecorder ? 'Expandir Canais' : 'Expandir'),
                    icon: Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: XmeyeColors.textSecondary,
                      size: 26,
                    ),
                    onPressed: () {
                      setState(() {
                        if (isExpanded) {
                          _expandedDeviceIds.remove(device.id);
                        } else {
                          _expandedDeviceIds.add(device.id);
                        }
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, thickness: 0.8),
          Container(
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFFAFAFC),
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _buildDeviceActionButton(
                    icon: Icons.history_rounded,
                    label: 'Gravações',
                    color: XmeyeColors.primary,
                    tooltip: 'Reprodução Remota (Gravações)',
                    onTap: () => _openPlayback(device),
                  ),
                ),
                Expanded(
                  child: _buildDeviceActionButton(
                    icon: Icons.tune_rounded,
                    label: kind.settingsShortLabel,
                    color: XmeyeColors.primary,
                    tooltip:
                        '${kind.settingsTitle} (Codificação, Disco, Movimento, Rede)',
                    onTap: () => _openDeviceSettings(device),
                  ),
                ),
                Expanded(
                  child: _buildDeviceActionButton(
                    icon: Icons.edit_outlined,
                    label: 'Editar',
                    color: XmeyeColors.textSecondary,
                    tooltip: 'Editar Credenciais / IP',
                    onTap: () => _openAddOrEditDevice(device),
                  ),
                ),
                Expanded(
                  child: _buildDeviceActionButton(
                    icon: Icons.delete_outline_rounded,
                    label: 'Excluir',
                    color: XmeyeColors.recordRed,
                    tooltip: 'Excluir Dispositivo',
                    onTap: () => _confirmDeleteDevice(device),
                  ),
                ),
              ],
            ),
          ),
          if (isExpanded) ...<Widget>[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: _buildChannelGrid(device, channels),
            ),
          ],
        ],
      ),
    );
  }

  /// Badge de conectividade. Para gravadores informa também a quantidade de
  /// canais; para câmeras avulsas mostra apenas o estado.
  Widget _buildStatusBadge(DeviceEntity device, {required bool hasError}) {
    final String text;
    final Color foreground;
    final Color background;
    if (device.isOnline) {
      text = device.kind.isRecorder
          ? 'Online • ${formatChannelCount(device.channelCount)}'
          : 'Online';
      foreground = const Color(0xFF2B8A3E);
      background = XmeyeColors.onlineGreen.withValues(alpha: 0.15);
    } else if (hasError) {
      text = 'Erro de Login';
      foreground = XmeyeColors.recordRed;
      background = XmeyeColors.recordRed.withValues(alpha: 0.15);
    } else {
      text = 'Offline';
      foreground = XmeyeColors.textSecondary;
      background = Colors.grey.withValues(alpha: 0.2);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }

  Widget _buildDeviceActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 20, color: color),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChannelGrid(DeviceEntity device, List<ChannelEntity> channels) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final int crossAxisCount = width < 560 ? 2 : (width < 960 ? 3 : 4);
        final double itemWidth =
            (width - ((crossAxisCount - 1) * 10)) / crossAxisCount;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: channels.map((ChannelEntity ch) {
                return SizedBox(
                  width: itemWidth,
                  child: _buildCameraCard(device, ch),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: _buildChannelFooter(device, compact: width < 450),
            ),
          ],
        );
      },
    );
  }

  /// Ações rápidas de visualização ao vivo coerentes com a quantidade de canais:
  /// - 1 canal: apenas "Assistir ao Vivo" (mosaicos não fazem sentido);
  /// - 2 a 4 canais: um único mosaico de 4 telas;
  /// - 5+ canais: mosaicos de 4 e 9 telas.
  List<_LiveAction> _liveActionsFor(DeviceEntity device) {
    if (!device.isMultiChannel) {
      return const <_LiveAction>[
        _LiveAction(
          label: 'Assistir ao Vivo',
          icon: Icons.play_arrow_rounded,
          gridCount: 1,
          isPrimary: true,
        ),
      ];
    }
    if (device.channelCount <= 4) {
      return const <_LiveAction>[
        _LiveAction(
          label: 'Ver Todos ao Vivo',
          icon: Icons.grid_view_rounded,
          gridCount: 4,
          isPrimary: true,
        ),
      ];
    }
    return const <_LiveAction>[
      _LiveAction(
        label: 'Mosaico 4 Telas',
        icon: Icons.grid_view_rounded,
        gridCount: 4,
      ),
      _LiveAction(
        label: 'Mosaico 9 Telas',
        icon: Icons.apps_rounded,
        gridCount: 9,
        isPrimary: true,
      ),
    ];
  }

  Widget _buildChannelFooter(DeviceEntity device, {required bool compact}) {
    final String info = device.isMultiChannel
        ? '${formatChannelCount(device.channelCount)} disponíveis'
        : 'Toque na imagem para abrir ao vivo';
    final Widget infoText = Text(
      info,
      style: const TextStyle(
        fontSize: 12,
        color: XmeyeColors.textSecondary,
        fontWeight: FontWeight.w500,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final List<_LiveAction> actions = _liveActionsFor(device);

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: infoText,
          ),
          Row(
            children: <Widget>[
              for (int i = 0; i < actions.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _buildLiveActionButton(
                    device,
                    actions[i],
                    compact: true,
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    }

    return Row(
      children: <Widget>[
        Expanded(child: infoText),
        for (final _LiveAction action in actions) ...<Widget>[
          const SizedBox(width: 8),
          _buildLiveActionButton(device, action, compact: false),
        ],
      ],
    );
  }

  Widget _buildLiveActionButton(
    DeviceEntity device,
    _LiveAction action, {
    required bool compact,
  }) {
    final double fontSize = compact ? 12 : 12.5;
    final EdgeInsets padding = EdgeInsets.symmetric(
      horizontal: compact ? 6 : 12,
      vertical: 8,
    );
    final Widget label = compact
        ? FittedBox(fit: BoxFit.scaleDown, child: Text(action.label))
        : Text(action.label);
    final Widget icon = Icon(action.icon, size: 17);
    void onPressed() => _openMonitor(
      device,
      initialChannel: 0,
      initialGridCount: action.gridCount,
    );

    if (action.isPrimary) {
      return ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: XmeyeColors.primary,
          foregroundColor: Colors.white,
          padding: padding,
          textStyle: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
        ),
        onPressed: onPressed,
        icon: icon,
        label: label,
      );
    }
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: padding,
        textStyle: TextStyle(fontSize: fontSize),
      ),
      onPressed: onPressed,
      icon: icon,
      label: label,
    );
  }

  Widget _buildCameraCard(DeviceEntity device, ChannelEntity ch) {
    final bool isDualLens = ch.isDualLens;
    // Em câmeras avulsas o canal é o próprio dispositivo: dispensa o código
    // "CH-01" e o atalho de gravações (já presente no cabeçalho do card).
    final bool showChannelInfo = device.isMultiChannel;
    final String channelSubtitle = <String>[
      showChannelInfo ? 'Canal ${ch.displayNumber}' : device.kind.label,
      if (isDualLens) 'Duas Lentes',
    ].join(' • ');
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      elevation: 1,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () =>
            _openMonitor(device, initialChannel: ch.index, initialGridCount: 1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Caixa de preview visual CCTV estilo profissional
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[Color(0xFF262A34), Color(0xFF14171E)],
                      ),
                    ),
                    child: Center(
                      child: Icon(
                        isDualLens
                            ? Icons.splitscreen_rounded
                            : Icons.videocam_rounded,
                        color: Colors.white.withValues(alpha: 0.35),
                        size: 32,
                      ),
                    ),
                  ),
                  // Badge do Canal (ex: CH-01)
                  if (showChannelInfo)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: XmeyeColors.primary.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          ch.codeLabel,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  // Badges superiores direitos: HD e 2 LENTES
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Tooltip(
                          message: isDualLens
                              ? 'Câmera com 2 lentes ativada (toque para alternar)'
                              : 'Toque para marcar como câmera de 2 lentes (dual lens)',
                          child: InkWell(
                            onTap: () => _toggleChannelDualLens(device, ch),
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isDualLens
                                    ? const Color(0xFFFF9800)
                                    : Colors.black38,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isDualLens ? '2 LENTES' : '1 LENTE',
                                style: TextStyle(
                                  color: isDualLens
                                      ? Colors.white
                                      : Colors.white70,
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            'HD',
                            style: TextStyle(
                              color: Color(0xFF00E5FF),
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Ícone sutil no canto inferior para indicar clique/play
                  Positioned(
                    bottom: 4,
                    right: 4,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        color: Colors.black45,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white70,
                        size: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Barra de informações do canal e atalho direto de gravação
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          ch.name.isNotEmpty
                              ? ch.name
                              : 'Câmera ${ch.displayNumber}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: XmeyeColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          channelSubtitle,
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: XmeyeColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showChannelInfo)
                    IconButton(
                      tooltip: 'Reprodução Remota (${ch.codeLabel})',
                      icon: const Icon(
                        Icons.history_rounded,
                        size: 20,
                        color: XmeyeColors.primary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      onPressed: () =>
                          _openPlayback(device, initialChannel: ch.index),
                    ),
                  IconButton(
                    tooltip: showChannelInfo
                        ? 'Configurar Câmera do ${ch.codeLabel} (IP, fluxo, movimento)'
                        : 'Configurar Imagem / Codificação',
                    icon: const Icon(
                      Icons.settings_outlined,
                      size: 18,
                      color: XmeyeColors.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    onPressed: () => _openCameraSettings(device, ch.index),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Descreve um atalho de visualização ao vivo exibido no rodapé do card.
class _LiveAction {
  final String label;
  final IconData icon;
  final int gridCount;
  final bool isPrimary;

  const _LiveAction({
    required this.label,
    required this.icon,
    required this.gridCount,
    this.isPrimary = false,
  });
}
