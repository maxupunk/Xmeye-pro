import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../data/network/rtsp_url_builder.dart';
import '../../data/repositories/local_device_repository.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';
import 'playback_screen.dart';

/// Tela de visualização ao vivo multi-canal replicando `MonitorActivity`
/// (`res/layout/activity_monitor.xml` + `NewMultiWinLayout` + `gv_monitor` + `center_menu`).
class MonitorScreen extends StatefulWidget {
  final DeviceEntity device;
  final IDeviceRepository repository;
  final int initialChannelIndex;
  final int? initialGridCount;

  const MonitorScreen({
    super.key,
    required this.device,
    required this.repository,
    this.initialChannelIndex = 0,
    this.initialGridCount,
  });

  @override
  State<MonitorScreen> createState() => _MonitorScreenState();
}

class _MonitorScreenState extends State<MonitorScreen> {
  late DeviceEntity _device;
  final Map<int, Player> _players = <int, Player>{};
  final Map<int, VideoController> _controllers = <int, VideoController>{};
  final Map<int, LiveChannelProxy> _proxies = <int, LiveChannelProxy>{};
  final Map<int, StreamQuality> _channelQualities = <int, StreamQuality>{};
  final Map<int, String?> _channelErrors = <int, String?>{};
  final Set<int> _openingChannels = <int>{};

  DvripClient? _ptzClient;
  Timer? _bitrateTimer;
  int _lastTotalBytes = 0;
  double _currentKbps = 0.0;

  late int _selectedChannel;
  int _gridCount = 4;
  int _previousGridCountBeforeSingle = 4;
  int _currentPage = 0;
  bool _isMuted = true;
  bool _isFullscreen = false;
  bool _showPtzPanel = false;
  int _ptzStepSpeed = 4;
  int _presetNumber = 1;

  @override
  void initState() {
    super.initState();
    _device = widget.device;
    _selectedChannel = widget.initialChannelIndex.clamp(
      0,
      (_device.channelCount > 0 ? _device.channelCount : 1) - 1,
    );
    _gridCount = widget.initialGridCount ??
        (_device.channelCount > 1 ? 4 : 1);
    if (_gridCount > 1) {
      _previousGridCountBeforeSingle = _gridCount;
      _currentPage = _selectedChannel ~/ _gridCount;
    }

    _startBitrateMonitor();
    _initSessionAndChannels();
  }

  void _startBitrateMonitor() {
    _bitrateTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      int total = 0;
      for (final LiveChannelProxy proxy in _proxies.values) {
        total += proxy.bytesReceived;
      }
      final int delta = total - _lastTotalBytes;
      _lastTotalBytes = total;
      if (mounted && delta >= 0) {
        setState(() {
          _currentKbps = delta / 1024.0;
        });
      }
    });
  }

  Future<void> _initSessionAndChannels() async {
    final DvripClient client = DvripClient(
      host: _device.host,
      port: _device.tcpPort,
    );
    final Result<DvripSessionInfo> res = await client.loginAndFetchInfo(
      username: _device.username,
      password: _device.password,
    );
    if (!mounted) {
      await client.close();
      return;
    }

    if (res is Success<DvripSessionInfo>) {
      _ptzClient = client;
      final DvripSessionInfo info = res.value;
      if (info.channelCount != _device.channelCount ||
          _device.channels.length != info.channels.length) {
        final DeviceEntity updated = _device.copyWith(
          isOnline: true,
          channelCount: info.channelCount,
          channels: info.channels,
          deviceType: info.deviceType,
          serialNumber: info.serialNumber.isNotEmpty
              ? info.serialNumber
              : _device.serialNumber,
        );
        await widget.repository.saveDevice(updated);
        if (!mounted) {
          return;
        }
        setState(() {
          _device = updated;
          if (widget.initialGridCount == null && updated.channelCount > 1) {
            _gridCount = 4;
            _previousGridCountBeforeSingle = 4;
          }
        });
      }
      await _syncVisiblePlayers();
    } else if (res is Failure<DvripSessionInfo>) {
      await client.close();
      setState(() {
        _channelErrors[_selectedChannel] = res.message;
      });
    }
  }

  List<int> _visibleChannels() {
    final int total = _device.channelCount;
    if (_gridCount == 1) {
      return <int>[_selectedChannel];
    }
    final int start = _currentPage * _gridCount;
    final List<int> list = <int>[];
    for (int i = 0; i < _gridCount; i++) {
      final int ch = start + i;
      if (ch < total) {
        list.add(ch);
      }
    }
    return list;
  }

  Future<void> _syncVisiblePlayers() async {
    final Set<int> visible = _visibleChannels().toSet();

    // Pausa/libera canais que saíram da página visível
    final List<int> toDispose = _players.keys
        .where((int ch) => !visible.contains(ch))
        .toList();
    for (final int ch in toDispose) {
      final Player? p = _players.remove(ch);
      _controllers.remove(ch);
      final LiveChannelProxy? proxy = _proxies.remove(ch);
      _openingChannels.remove(ch);
      await proxy?.stop();
      await p?.dispose();
    }

    // Abre os canais visíveis em paralelo para resposta rápida no mosaico
    final List<Future<void>> tasks = <Future<void>>[];
    for (final int ch in visible) {
      if (!_players.containsKey(ch) && !_openingChannels.contains(ch)) {
        final StreamQuality defaultQuality = _gridCount == 1
            ? StreamQuality.hdMain
            : StreamQuality.sdExtra;
        final StreamQuality quality =
            _channelQualities[ch] ?? defaultQuality;
        _channelQualities[ch] = quality;
        tasks.add(_openChannelStream(ch, quality));
      }
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
    await _applyAudioFocus();
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openChannelStream(
    int channelIndex,
    StreamQuality quality,
  ) async {
    _openingChannels.add(channelIndex);
    if (mounted) {
      setState(() {
        _channelErrors[channelIndex] = null;
      });
    }

    try {
      final LiveChannelProxy? oldProxy = _proxies.remove(channelIndex);
      await oldProxy?.stop();

      final LiveChannelProxy proxy = LiveChannelProxy();
      _proxies[channelIndex] = proxy;

      final Result<String> proxyRes = await proxy.start(
        device: _device,
        channelIndex: channelIndex,
        quality: quality,
      );

      if (!mounted) {
        await proxy.stop();
        return;
      }

      if (proxyRes is Failure<String>) {
        setState(() {
          _channelErrors[channelIndex] = proxyRes.message;
        });
        return;
      }

      Player? player = _players[channelIndex];
      if (player == null) {
        player = Player(
          configuration: const PlayerConfiguration(
            bufferSize: 2 * 1024 * 1024,
          ),
        );
        // Otimização de baixa latência no libmpv para fluxos H.264/HEVC Annex-B ao vivo
        final dynamic platformPlayer = player.platform;
        if (platformPlayer is NativePlayer) {
          try {
            await platformPlayer.setProperty('cache', 'no');
            await platformPlayer.setProperty('untimed', 'yes');
            await platformPlayer.setProperty(
              'demuxer-lavf-probesize',
              '32768',
            );
            await platformPlayer.setProperty(
              'demuxer-lavf-analyzeduration',
              '0',
            );
          } catch (_) {}
        }
        _players[channelIndex] = player;
        _controllers[channelIndex] = VideoController(player);
      }

      await player.setVolume(
        (!_isMuted && channelIndex == _selectedChannel) ? 100.0 : 0.0,
      );
      await player.open(Media(proxyRes.dataOrNull!), play: true);
      if (mounted) {
        setState(() {});
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _channelErrors[channelIndex] = 'Erro no canal ${channelIndex + 1}: $e';
        });
      }
    } finally {
      _openingChannels.remove(channelIndex);
    }
  }

  Future<void> _applyAudioFocus() async {
    for (final MapEntry<int, Player> entry in _players.entries) {
      final bool enableAudio = !_isMuted && entry.key == _selectedChannel;
      try {
        await entry.value.setVolume(enableAudio ? 100.0 : 0.0);
      } catch (_) {}
    }
  }

  void _setGridLayout(int newGridCount) {
    if (_gridCount == newGridCount) {
      return;
    }
    setState(() {
      if (newGridCount > 1) {
        _previousGridCountBeforeSingle = newGridCount;
        _currentPage = _selectedChannel ~/ newGridCount;
      }
      _gridCount = newGridCount;
    });
    widget.repository.savePreferredGridCount(newGridCount);
    _syncVisiblePlayers();
  }

  void _onCellDoubleTap(int channelIndex) {
    setState(() {
      _selectedChannel = channelIndex;
      if (_gridCount == 1) {
        _gridCount = _previousGridCountBeforeSingle;
        _currentPage = _selectedChannel ~/ _gridCount;
      } else {
        _previousGridCountBeforeSingle = _gridCount;
        _gridCount = 1;
      }
    });
    _syncVisiblePlayers();
  }

  Future<void> _toggleSelectedQuality() async {
    final StreamQuality current =
        _channelQualities[_selectedChannel] ?? StreamQuality.sdExtra;
    final StreamQuality next = current == StreamQuality.hdMain
        ? StreamQuality.sdExtra
        : StreamQuality.hdMain;
    setState(() {
      _channelQualities[_selectedChannel] = next;
    });
    await _openChannelStream(_selectedChannel, next);
  }

  Future<void> _captureSnapshot() async {
    final Player? player = _players[_selectedChannel];
    if (player == null) {
      return;
    }
    try {
      final Uint8List? pngBytes = await player.screenshot();
      if (pngBytes == null || pngBytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Aguarde o quadro de vídeo carregar para capturar.'),
            ),
          );
        }
        return;
      }
      if (widget.repository is LocalDeviceRepository) {
        final LocalDeviceRepository localRepo =
            widget.repository as LocalDeviceRepository;
        final Result<File> saved = await localRepo.saveSnapshotBytes(
          deviceName: _device.name,
          channelNumber: _selectedChannel + 1,
          pngBytes: pngBytes,
        );
        if (!mounted) {
          return;
        }
        if (saved is Success<File>) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Foto salva no Álbum: ${saved.value.path}'),
              backgroundColor: XmeyeColors.primary,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao capturar imagem: $e')),
        );
      }
    }
  }

  Future<void> _sendPtzCommand(
    PtzCommand cmd, {
    bool stop = false,
    int preset = -1,
  }) async {
    final DvripClient? client = _ptzClient;
    if (client == null || !client.isConnected) {
      return;
    }
    await client.sendPtz(
      channel: _selectedChannel,
      command: cmd,
      step: _ptzStepSpeed,
      preset: preset,
      stop: stop,
    );
  }

  @override
  void dispose() {
    _bitrateTimer?.cancel();
    _ptzClient?.close();
    for (final LiveChannelProxy proxy in _proxies.values) {
      proxy.stop();
    }
    _proxies.clear();
    for (final Player p in _players.values) {
      p.dispose();
    }
    _players.clear();
    _controllers.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    final ChannelEntity activeChannel =
        _selectedChannel < channels.length
            ? channels[_selectedChannel]
            : ChannelEntity(
                index: _selectedChannel,
                name: 'CANAL ${_selectedChannel + 1}',
              );
    final StreamQuality activeQuality =
        _channelQualities[_selectedChannel] ?? StreamQuality.sdExtra;

    return Scaffold(
      backgroundColor:
          _isFullscreen ? Colors.black : XmeyeColors.background,
      appBar: _isFullscreen
          ? null
          : AppBar(
              title: Text(
                '${_device.name} - ${activeChannel.codeLabel} (${activeChannel.name})',
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: _toggleSelectedQuality,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: XmeyeColors.primary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      activeQuality.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Tela Cheia',
                  icon: const Icon(Icons.fullscreen),
                  onPressed: () =>
                      setState(() => _isFullscreen = !_isFullscreen),
                ),
              ],
            ),
      body: Column(
        children: <Widget>[
          if (!_isFullscreen)
            Container(
              width: double.infinity,
              color: XmeyeColors.monitorDarkBg,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.fiber_manual_record,
                    size: 10,
                    color: XmeyeColors.onlineGreen,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'DVRIP ${_device.host}:${_device.tcpPort} • '
                    'Canal ${activeChannel.displayNumber}/${_device.channelCount} • '
                    '${_currentKbps.toStringAsFixed(1)} KB/s',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  if (_gridCount > 1 &&
                      _device.channelCount > _gridCount) ...<Widget>[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: const Icon(
                        Icons.chevron_left,
                        color: Colors.white,
                        size: 20,
                      ),
                      onPressed: _currentPage > 0
                          ? () {
                              setState(() => _currentPage--);
                              _syncVisiblePlayers();
                            }
                          : null,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        'Pág ${_currentPage + 1}/${((_device.channelCount - 1) ~/ _gridCount) + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: const Icon(
                        Icons.chevron_right,
                        color: Colors.white,
                        size: 20,
                      ),
                      onPressed: (_currentPage + 1) * _gridCount <
                              _device.channelCount
                          ? () {
                              setState(() => _currentPage++);
                              _syncVisiblePlayers();
                            }
                          : null,
                    ),
                  ],
                ],
              ),
            ),

          Expanded(
            flex: _isFullscreen ? 10 : 6,
            child: Stack(
              children: <Widget>[
                Container(
                  color: Colors.black,
                  child: _buildVideoGrid(channels),
                ),
                if (_isFullscreen)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: FloatingActionButton.small(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                      onPressed: () =>
                          setState(() => _isFullscreen = false),
                      child: const Icon(Icons.fullscreen_exit),
                    ),
                  ),
              ],
            ),
          ),

          if (!_isFullscreen) ...<Widget>[
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: <Widget>[
                  _buildCenterAction(
                    icon: _isMuted ? Icons.volume_off : Icons.volume_up,
                    label: _isMuted ? 'Sem Áudio' : 'Áudio Ativo',
                    isActive: !_isMuted,
                    onTap: () {
                      setState(() => _isMuted = !_isMuted);
                      _applyAudioFocus();
                    },
                  ),
                  _buildCenterAction(
                    icon: Icons.camera_alt_outlined,
                    label: 'Capturar',
                    onTap: _captureSnapshot,
                  ),
                  _buildCenterAction(
                    icon: Icons.hd_outlined,
                    label: 'Fluxo ${activeQuality.label}',
                    isActive: activeQuality == StreamQuality.hdMain,
                    onTap: _toggleSelectedQuality,
                  ),
                  _buildCenterAction(
                    icon: Icons.control_camera,
                    label: 'PTZ',
                    isActive: _showPtzPanel,
                    onTap: () =>
                        setState(() => _showPtzPanel = !_showPtzPanel),
                  ),
                  _buildCenterAction(
                    icon: Icons.refresh,
                    label: 'Reconectar',
                    onTap: () => _openChannelStream(
                      _selectedChannel,
                      activeQuality,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            Expanded(
              flex: 4,
              child: _showPtzPanel
                  ? _buildPtzConsole()
                  : _buildMonitorFunctionGrid(channels),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildVideoGrid(List<ChannelEntity> channels) {
    final int side = switch (_gridCount) {
      1 => 1,
      4 => 2,
      9 => 3,
      16 => 4,
      _ => 2,
    };
    final int startChannel =
        _gridCount == 1 ? _selectedChannel : _currentPage * _gridCount;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double cellWidth = constraints.maxWidth / side;
        final double cellHeight = constraints.maxHeight / side;

        return Column(
          children: List<Widget>.generate(side, (int row) {
            return Expanded(
              child: Row(
                children: List<Widget>.generate(side, (int col) {
                  final int cellOffset = row * side + col;
                  final int channelIdx = _gridCount == 1
                      ? _selectedChannel
                      : startChannel + cellOffset;
                  final bool isValidChannel =
                      channelIdx < _device.channelCount;
                  final bool isSelected = channelIdx == _selectedChannel;

                  return SizedBox(
                    width: cellWidth,
                    height: cellHeight,
                    child: _buildVideoCell(
                      channelIdx: channelIdx,
                      channels: channels,
                      isValidChannel: isValidChannel,
                      isSelected: isSelected,
                    ),
                  );
                }),
              ),
            );
          }),
        );
      },
    );
  }

  Widget _buildVideoCell({
    required int channelIdx,
    required List<ChannelEntity> channels,
    required bool isValidChannel,
    required bool isSelected,
  }) {
    final VideoController? controller = _controllers[channelIdx];
    final ChannelEntity? chEntity =
        (isValidChannel && channelIdx < channels.length)
            ? channels[channelIdx]
            : null;
    final StreamQuality quality =
        _channelQualities[channelIdx] ?? StreamQuality.sdExtra;
    final String? errorMsg = _channelErrors[channelIdx];

    return GestureDetector(
      onTap: isValidChannel
          ? () {
              setState(() => _selectedChannel = channelIdx);
              _applyAudioFocus();
            }
          : null,
      onDoubleTap: isValidChannel ? () => _onCellDoubleTap(channelIdx) : null,
      child: Container(
        decoration: BoxDecoration(
          color: XmeyeColors.videoCellBg,
          border: Border.all(
            color: isSelected ? XmeyeColors.onlineBlue : Colors.black87,
            width: isSelected ? 2.0 : 0.6,
          ),
        ),
        child: !isValidChannel
            ? const Center(
                child: Text(
                  'Sem Canal',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (errorMsg != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(
                              Icons.videocam_off_outlined,
                              color: Colors.white54,
                              size: 28,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              errorMsg,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (controller != null)
                    Video(
                      controller: controller,
                      controls: NoVideoControls,
                      fit: BoxFit.fill,
                    )
                  else
                    const Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: XmeyeColors.primary,
                      ),
                    ),
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        chEntity != null
                            ? '${chEntity.codeLabel} ${chEntity.name}'
                            : 'CH-${channelIdx + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: quality == StreamQuality.hdMain
                            ? XmeyeColors.primary.withValues(alpha: 0.85)
                            : Colors.black54,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        quality.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildCenterAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isActive = false,
  }) {
    final Color color =
        isActive ? XmeyeColors.primary : XmeyeColors.textPrimary;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: color,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMonitorFunctionGrid(List<ChannelEntity> channels) {
    final List<_MonitorFuncItem> items = <_MonitorFuncItem>[
      _MonitorFuncItem(
        icon: Icons.crop_square,
        title: '1 Tela',
        isSelected: _gridCount == 1,
        onTap: () => _setGridLayout(1),
      ),
      _MonitorFuncItem(
        icon: Icons.grid_view,
        title: '4 Telas',
        isSelected: _gridCount == 4,
        onTap: () => _setGridLayout(4),
      ),
      _MonitorFuncItem(
        icon: Icons.apps,
        title: '9 Telas',
        isSelected: _gridCount == 9,
        onTap: () => _setGridLayout(9),
      ),
      _MonitorFuncItem(
        icon: Icons.grid_4x4,
        title: '16 Telas',
        isSelected: _gridCount == 16,
        onTap: () => _setGridLayout(16),
      ),
      _MonitorFuncItem(
        icon: Icons.history,
        title: 'Reprodução Remota',
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PlaybackScreen(
                device: _device,
                initialChannelIndex: _selectedChannel,
              ),
            ),
          );
        },
      ),
      _MonitorFuncItem(
        icon: Icons.control_camera,
        title: 'PTZ / Console',
        onTap: () => setState(() => _showPtzPanel = true),
      ),
      _MonitorFuncItem(
        icon: Icons.high_quality,
        title: 'Alternar HD / SD',
        onTap: _toggleSelectedQuality,
      ),
      _MonitorFuncItem(
        icon: Icons.fullscreen,
        title: 'Tela Cheia',
        onTap: () => setState(() => _isFullscreen = true),
      ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: items.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisExtent: 68,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemBuilder: (BuildContext context, int index) {
              final _MonitorFuncItem item = items[index];
              return Material(
                color: item.isSelected
                    ? XmeyeColors.primary.withValues(alpha: 0.12)
                    : Colors.white,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: item.onTap,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        item.icon,
                        color: item.isSelected
                            ? XmeyeColors.primary
                            : XmeyeColors.textPrimary,
                        size: 24,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: item.isSelected
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: item.isSelected
                              ? XmeyeColors.primary
                              : XmeyeColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          const Text(
            'Troca Rápida de Canal:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: XmeyeColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: channels.map((ChannelEntity ch) {
              final bool active = ch.index == _selectedChannel;
              return ChoiceChip(
                label: Text('${ch.codeLabel}: ${ch.name}'),
                selected: active,
                selectedColor: XmeyeColors.primary.withValues(alpha: 0.2),
                onSelected: (_) {
                  setState(() {
                    _selectedChannel = ch.index;
                    if (_gridCount > 1) {
                      _currentPage = _selectedChannel ~/ _gridCount;
                    }
                  });
                  _syncVisiblePlayers();
                },
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildPtzConsole() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SingleChildScrollView(
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.control_camera, color: XmeyeColors.primary),
                const SizedBox(width: 8),
                Text(
                  'Console PTZ — Canal ${_selectedChannel + 1}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => setState(() => _showPtzPanel = false),
                  icon: const Icon(Icons.close, size: 18),
                  label: const Text('Voltar ao Menu'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 24,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 156,
                  height: 156,
                  child: GridView.count(
                    crossAxisCount: 3,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    children: <Widget>[
                      _ptzDirButton(Icons.north_west, PtzCommand.directionLeftUp),
                      _ptzDirButton(Icons.north, PtzCommand.directionUp),
                      _ptzDirButton(Icons.north_east, PtzCommand.directionRightUp),
                      _ptzDirButton(Icons.west, PtzCommand.directionLeft),
                      const Center(
                        child: Icon(
                          Icons.gamepad_outlined,
                          color: XmeyeColors.primary,
                        ),
                      ),
                      _ptzDirButton(Icons.east, PtzCommand.directionRight),
                      _ptzDirButton(Icons.south_west, PtzCommand.directionLeftDown),
                      _ptzDirButton(Icons.south, PtzCommand.directionDown),
                      _ptzDirButton(Icons.south_east, PtzCommand.directionRightDown),
                    ],
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          _ptzHoldChip('Zoom -', PtzCommand.zoomWide),
                          _ptzHoldChip('Zoom +', PtzCommand.zoomTile),
                          _ptzHoldChip('Foco -', PtzCommand.focusFar),
                          _ptzHoldChip('Foco +', PtzCommand.focusNear),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Text(
                            'Velocidade: $_ptzStepSpeed',
                            style: const TextStyle(fontSize: 12),
                          ),
                          Expanded(
                            child: Slider(
                              value: _ptzStepSpeed.toDouble(),
                              min: 1,
                              max: 8,
                              divisions: 7,
                              onChanged: (double v) =>
                                  setState(() => _ptzStepSpeed = v.round()),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: <Widget>[
                          const Text('Preset:', style: TextStyle(fontSize: 12)),
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline, size: 18),
                            onPressed: _presetNumber > 1
                                ? () => setState(() => _presetNumber--)
                                : null,
                          ),
                          Text(
                            '$_presetNumber',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          IconButton(
                            icon: const Icon(Icons.add_circle_outline, size: 18),
                            onPressed: _presetNumber < 255
                                ? () => setState(() => _presetNumber++)
                                : null,
                          ),
                          const Spacer(),
                          OutlinedButton(
                            onPressed: () => _sendPtzCommand(
                              PtzCommand.gotoPreset,
                              preset: _presetNumber,
                            ),
                            child: const Text('Ir'),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: () => _sendPtzCommand(
                              PtzCommand.setPreset,
                              preset: _presetNumber,
                            ),
                            child: const Text('Salvar'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _ptzDirButton(IconData icon, PtzCommand command) {
    return GestureDetector(
      onTapDown: (_) => _sendPtzCommand(command, stop: false),
      onTapUp: (_) => _sendPtzCommand(command, stop: true),
      onTapCancel: () => _sendPtzCommand(command, stop: true),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: XmeyeColors.background,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 20, color: XmeyeColors.textPrimary),
      ),
    );
  }

  Widget _ptzHoldChip(String label, PtzCommand command) {
    return GestureDetector(
      onTapDown: (_) => _sendPtzCommand(command, stop: false),
      onTapUp: (_) => _sendPtzCommand(command, stop: true),
      onTapCancel: () => _sendPtzCommand(command, stop: true),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: XmeyeColors.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: XmeyeColors.primary,
          ),
        ),
      ),
    );
  }
}

class _MonitorFuncItem {
  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final bool isSelected;

  const _MonitorFuncItem({
    required this.icon,
    required this.title,
    required this.onTap,
    this.isSelected = false,
  });
}
