import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../data/network/native_audio_service.dart';
import '../../data/network/rtsp_url_builder.dart';
import '../../data/network/talk_intercom_service.dart';
import '../../data/repositories/local_device_repository.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';
import '../widgets/surveillance_zoom_viewer.dart';
import 'nvr_settings_screen.dart';
import 'playback_screen.dart';

/// Identificador de qual metade da lente dupla está sendo exibida quando dividida.
enum DualSubLens {
  top,
  bottom,
}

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
  AppSettingsEntity _settings = const AppSettingsEntity();
  final Map<int, Player> _players = <int, Player>{};
  final Map<int, VideoController> _controllers = <int, VideoController>{};
  final Map<int, LiveChannelProxy> _proxies = <int, LiveChannelProxy>{};
  final Map<int, StreamQuality> _channelQualities = <int, StreamQuality>{};
  final Map<int, String?> _channelErrors = <int, String?>{};
  final Set<int> _openingChannels = <int>{};
  final Set<int> _dualLensChannels = <int>{};
  DualLensMode _dualLensMode = DualLensMode.doubleHeight;

  DvripClient? _ptzClient;
  Timer? _bitrateTimer;
  int _lastTotalBytes = 0;
  final ValueNotifier<double> _kbpsNotifier = ValueNotifier<double>(0.0);

  late int _selectedChannel;
  int _gridCount = 4;
  int _previousGridCountBeforeSingle = 4;
  int _currentPage = 0;
  bool _isMuted = true;
  bool _isFullscreen = false;
  bool _showPtzPanel = false;
  bool _showTalkPanel = false;
  bool _showOverlayControls = true;
  bool _showPtzOverlay = false;
  Timer? _overlayTimer;
  final Set<int> _audioVerifiedChannels = <int>{};
  final TalkIntercomService _talkService = TalkIntercomService();
  TalkTargetMode _talkTargetMode = TalkTargetMode.ipcChannel;
  bool _isTalkActive = false;
  bool _isTalkConnecting = false;
  bool _isHandsFreeTalk = false;
  DateTime? _talkPointerDownAt;
  bool _pendingPushToTalkRelease = false;
  int _ptzStepSpeed = 4;
  int _presetNumber = 1;
  Timer? _ptzWatchdogTimer;
  Timer? _ptzPulseStopTimer;
  DateTime? _ptzStartTime;
  PtzCommand? _activePtzCommand;
  int _activePtzChannel = -1;
  bool _isPtzMoving = false;
  bool _ptzStopRequested = false;
  final ScrollController _channelScrollController = ScrollController();
  final ScrollController _bottomScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _resetOverlayTimer();
    _device = widget.device;
    _selectedChannel = widget.initialChannelIndex.clamp(
      0,
      (_device.channelCount > 0 ? _device.channelCount : 1) - 1,
    );
    _gridCount = widget.initialGridCount ??
        (_device.channelCount > 1 ? 4 : 1);

    // Inicializa canais configurados como lente dupla
    for (final ChannelEntity ch in _device.effectiveChannels) {
      if (ch.isDualLens) {
        _dualLensChannels.add(ch.index);
      }
    }

    if (_gridCount > 1) {
      _previousGridCountBeforeSingle = _gridCount;
      _currentPage = _pageIndexForChannel(_selectedChannel);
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
        _kbpsNotifier.value = delta / 1024.0;
      }
    });
  }

  Future<void> _initSessionAndChannels() async {
    final AppSettingsEntity settings = await widget.repository.loadSettings();
    if (mounted) {
      setState(() {
        _settings = settings;
        _dualLensMode = settings.dualLensMode;
        _isMuted = !settings.autoAudioOnSelect;
        if (widget.initialGridCount == null && _device.channelCount > 1) {
          _gridCount = settings.defaultGridCount;
          _previousGridCountBeforeSingle = settings.defaultGridCount;
          _currentPage = _pageIndexForChannel(_selectedChannel);
        }
      });
    }

    final DvripClient client = DvripClient(
      host: _device.host,
      port: _device.tcpPort,
      timeout: Duration(seconds: settings.dvripTimeoutSeconds.clamp(2, 30)),
      keepAliveInterval: Duration(seconds: settings.keepAliveSeconds.clamp(5, 120)),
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
      _ptzClient?.close();
      _ptzClient = client;
      final DvripSessionInfo info = res.value;
      final List<ChannelEntity> mergedChannels = _device.mergeRemoteChannels(
        info.channels,
        remoteChannelCount: info.channelCount,
      );
      final DeviceEntity updated = _device.copyWith(
        isOnline: true,
        channelCount: info.channelCount,
        channels: mergedChannels,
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
        for (final ChannelEntity ch in updated.effectiveChannels) {
          if (ch.isDualLens) {
            _dualLensChannels.add(ch.index);
          }
        }
        if (widget.initialGridCount == null && updated.channelCount > 1) {
          _gridCount = settings.defaultGridCount;
          _previousGridCountBeforeSingle = settings.defaultGridCount;
          _currentPage = _pageIndexForChannel(_selectedChannel);
        }
      });
      await _syncVisiblePlayers();
    } else if (res is Failure<DvripSessionInfo>) {
      await client.close();
      setState(() {
        _channelErrors[_selectedChannel] = res.message;
      });
    }
  }

  /// Calcula as páginas dinâmicas de canais respeitando a capacidade visual da grade.
  /// No modo 4 Telas com lente dupla em 2x altura, a câmera dupla ocupa 2 slots de altura,
  /// permitindo exatamente 3 câmeras na página (1 dupla + 2 normais).
  List<List<int>> _computePages() {
    final int total = _device.channelCount;
    if (total == 0) {
      return <List<int>>[<int>[]];
    }
    if (_gridCount == 1) {
      return List<List<int>>.generate(total, (int i) => <int>[i]);
    }

    if (_gridCount == 4 && _dualLensMode == DualLensMode.doubleHeight) {
      final List<List<int>> pages = <List<int>>[];
      List<int> current = <int>[];
      int currentWeight = 0;

      for (int ch = 0; ch < total; ch++) {
        final bool isDual = _dualLensChannels.contains(ch);
        final int weight = isDual ? 2 : 1;

        if (currentWeight + weight > 4 && current.isNotEmpty) {
          pages.add(current);
          current = <int>[];
          currentWeight = 0;
        }

        current.add(ch);
        currentWeight += weight;

        if (currentWeight >= 4) {
          pages.add(current);
          current = <int>[];
          currentWeight = 0;
        }
      }

      if (current.isNotEmpty) {
        pages.add(current);
      }
      return pages.isNotEmpty ? pages : <List<int>>[<int>[]];
    }

    // Grid 4 (sem 2x altura), 9 ou 16: divisão uniforme
    final List<List<int>> pages = <List<int>>[];
    for (int i = 0; i < total; i += _gridCount) {
      final int end = (i + _gridCount < total) ? i + _gridCount : total;
      pages.add(List<int>.generate(end - i, (int idx) => i + idx));
    }
    return pages.isNotEmpty ? pages : <List<int>>[<int>[]];
  }

  /// Retorna o índice da página onde o canal informado está alocado.
  int _pageIndexForChannel(int channel) {
    final List<List<int>> pages = _computePages();
    for (int p = 0; p < pages.length; p++) {
      if (pages[p].contains(channel)) {
        return p;
      }
    }
    return 0;
  }

  List<int> _visibleChannels() {
    if (_gridCount == 1) {
      return <int>[_selectedChannel];
    }
    final List<List<int>> pages = _computePages();
    final int safePage = _currentPage.clamp(0, pages.length - 1);
    return pages[safePage];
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

    // Abre os canais visíveis e sincroniza a qualidade adequada (definida nas Configurações)
    final AppSettingsEntity settings = _settings;
    for (final int ch in visible) {
      final StreamQuality defaultQuality = _gridCount == 1
          ? settings.singleStreamQuality
          : settings.gridStreamQuality;
      final StreamQuality currentQuality =
          _channelQualities[ch] ?? defaultQuality;

      final bool isRunning = _players.containsKey(ch);
      final bool isOpening = _openingChannels.contains(ch);
      final bool needsQualitySwitch = isRunning &&
          ((_gridCount == 1 &&
                  currentQuality != settings.singleStreamQuality) ||
              (_gridCount > 1 &&
                  currentQuality != settings.gridStreamQuality));

      if ((!isRunning && !isOpening) || needsQualitySwitch) {
        final StreamQuality nextQuality = _gridCount == 1
            ? settings.singleStreamQuality
            : settings.gridStreamQuality;
        _channelQualities[ch] = nextQuality;
        unawaited(_openChannelStream(ch, nextQuality));
      }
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

    LiveChannelProxy? proxyInstance;
    try {
      final LiveChannelProxy? oldProxy = _proxies.remove(channelIndex);
      await oldProxy?.stop();

      final LiveChannelProxy proxy = LiveChannelProxy()
        ..isAudioEnabled = !_isMuted && channelIndex == _selectedChannel;
      proxyInstance = proxy;
      _proxies[channelIndex] = proxy;

      final Result<String> proxyRes = await proxy.start(
        device: _device,
        channelIndex: channelIndex,
        quality: quality,
        timeout: Duration(seconds: _settings.dvripTimeoutSeconds.clamp(2, 30)),
        keepAliveInterval:
            Duration(seconds: _settings.keepAliveSeconds.clamp(5, 120)),
      );

      if (!mounted) {
        await proxy.stop();
        return;
      }

      // Se o proxy atual já foi substituído por outra requisição mais recente, descarta
      if (_proxies[channelIndex] != proxy) {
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
        // Otimização libmpv: perfil de baixa latência contínua e suave (sem interrupções / sem supapo)
        final dynamic platformPlayer = player.platform;
        if (platformPlayer is NativePlayer) {
          try {
            await platformPlayer.setProperty('profile', 'low-latency');
            await platformPlayer.setProperty('untimed', 'no');
            await platformPlayer.setProperty('cache-pause', 'no');
            await platformPlayer.setProperty('demuxer-lavf-analyzeduration', '0.1');
            await platformPlayer.setProperty('demuxer-lavf-probesize', '131072');
            await platformPlayer.setProperty('demuxer-readahead-secs', '0.1');
            await platformPlayer.setProperty('video-sync', 'audio');
            await platformPlayer.setProperty('framedrop', 'vo');
          } catch (_) {}
        }

        // Auto-detecção de câmera dupla (sensor empilhado com proporção vertical < 1.18)
        player.stream.videoParams.listen((VideoParams params) {
          final int? w = params.w;
          final int? h = params.h;
          if (w != null && h != null && w > 0 && h > 0) {
            final double ratio = w / h;
            if (ratio < 1.18 && !_dualLensChannels.contains(channelIndex)) {
              if (mounted) {
                final List<ChannelEntity> updatedChannels =
                    _device.effectiveChannels.map((ChannelEntity c) {
                  if (c.index == channelIndex) {
                    return c.copyWith(isDualLens: true);
                  }
                  return c;
                }).toList();
                final DeviceEntity updatedDev =
                    _device.copyWith(channels: updatedChannels);
                setState(() {
                  _device = updatedDev;
                  _dualLensChannels.add(channelIndex);
                  _currentPage = _pageIndexForChannel(_selectedChannel);
                });
                unawaited(widget.repository.saveDevice(updatedDev));
                _syncVisiblePlayers();
              }
            }
          }
        });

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
      if (mounted && _proxies[channelIndex] == proxyInstance) {
        setState(() {
          _channelErrors[channelIndex] = 'Erro no canal ${channelIndex + 1}: $e';
        });
      }
    } finally {
      if (_proxies[channelIndex] == proxyInstance) {
        _openingChannels.remove(channelIndex);
      }
    }
  }

  Future<void> _applyAudioFocus() async {
    for (final MapEntry<int, LiveChannelProxy> entry in _proxies.entries) {
      entry.value.isAudioEnabled = !_isMuted && entry.key == _selectedChannel;
    }
    for (final MapEntry<int, Player> entry in _players.entries) {
      final bool enableAudio = !_isMuted && entry.key == _selectedChannel;
      try {
        await entry.value.setVolume(enableAudio ? 100.0 : 0.0);
      } catch (_) {}
    }
    if (_isMuted) {
      await NativeAudioService.instance.stopPlayback();
    } else {
      unawaited(_ensureSelectedChannelAudioOnNvr(_selectedChannel));
    }
  }

  Future<void> _ensureSelectedChannelAudioOnNvr(int channelIndex) async {
    if (_audioVerifiedChannels.contains(channelIndex)) {
      return;
    }
    final DvripClient? client = _ptzClient;
    if (client == null || !client.isConnected) {
      return;
    }
    _audioVerifiedChannels.add(channelIndex);
    final Result<bool> res =
        await client.ensureChannelAudioEnabled(channelIndex);
    if (!mounted) {
      return;
    }
    if (res is Success<bool> && res.value) {
      // O fluxo estava com AudioEnable = false no NVR e acabou de ser ativado;
      // reconecta o stream do canal para que o NVR passe a enviar os pacotes 0xFA de áudio!
      final StreamQuality quality =
          _channelQualities[channelIndex] ?? StreamQuality.sdExtra;
      await _openChannelStream(channelIndex, quality);
    }
  }

  Future<void> _startTalkSession({required bool handsFree}) async {
    if (_isTalkConnecting) {
      return;
    }
    _pendingPushToTalkRelease = false;
    if (_talkService.isSessionActive &&
        _talkService.activeChannel == _selectedChannel &&
        _talkService.targetMode == _talkTargetMode) {
      await _talkService.setTransmitting(true);
      if (mounted) {
        setState(() {
          _isTalkActive = true;
          _isHandsFreeTalk = handsFree;
        });
      }
      return;
    }

    setState(() {
      _isTalkConnecting = true;
      _isHandsFreeTalk = handsFree;
    });

    final Result<void> res = await _talkService.startTalk(
      device: _device,
      channelIndex: _selectedChannel,
      mode: _talkTargetMode,
      timeout: Duration(seconds: _settings.dvripTimeoutSeconds.clamp(3, 15)),
    );

    if (!mounted) {
      await _talkService.stopTalk();
      return;
    }

    if (res is Failure<void>) {
      setState(() {
        _isTalkConnecting = false;
        _isTalkActive = false;
        _isHandsFreeTalk = false;
        _pendingPushToTalkRelease = false;
      });
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: XmeyeColors.recordRed,
        ),
      );
      return;
    }

    if (_pendingPushToTalkRelease && !_isHandsFreeTalk) {
      _pendingPushToTalkRelease = false;
      await _endTalkSession();
      return;
    }

    setState(() {
      _isTalkConnecting = false;
      _isTalkActive = true;
    });
  }

  Future<void> _stopPushToTalk() async {
    if (_isHandsFreeTalk) {
      return;
    }
    if (_isTalkConnecting) {
      _pendingPushToTalkRelease = true;
      return;
    }
    await _endTalkSession();
  }

  Future<void> _endTalkSession() async {
    _pendingPushToTalkRelease = false;
    await _talkService.stopTalk();
    if (mounted) {
      setState(() {
        _isTalkActive = false;
        _isTalkConnecting = false;
        _isHandsFreeTalk = false;
      });
    }
  }

  Future<void> _toggleHandsFreeTalk() async {
    if (_isTalkActive || _isTalkConnecting) {
      await _endTalkSession();
    } else {
      await _startTalkSession(handsFree: true);
    }
  }

  void _setGridLayout(int newGridCount) {
    if (_gridCount == newGridCount) {
      return;
    }
    setState(() {
      _gridCount = newGridCount;
      if (newGridCount > 1) {
        _previousGridCountBeforeSingle = newGridCount;
        _currentPage = _pageIndexForChannel(_selectedChannel);
      } else {
        _currentPage = _selectedChannel;
      }
    });
    widget.repository.savePreferredGridCount(newGridCount);
    _syncVisiblePlayers();
  }

  void _onCellDoubleTap(int channelIndex) {
    setState(() {
      _selectedChannel = channelIndex;
      if (_gridCount == 1) {
        _gridCount = _previousGridCountBeforeSingle;
        _currentPage = _pageIndexForChannel(_selectedChannel);
      } else {
        _previousGridCountBeforeSingle = _gridCount;
        _gridCount = 1;
        _currentPage = _selectedChannel;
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

  PtzCommand _resolvePtzCommand(PtzCommand original) {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    if (_selectedChannel < 0 || _selectedChannel >= channels.length) {
      return original;
    }
    return channels[_selectedChannel].adjustPtzCommand(original);
  }

  Future<void> _startPtzCommand(PtzCommand cmd) async {
    final DvripClient? client = _ptzClient;
    if (client == null || !client.isConnected) {
      return;
    }

    _ptzWatchdogTimer?.cancel();
    _ptzPulseStopTimer?.cancel();
    _ptzWatchdogTimer = null;
    _ptzPulseStopTimer = null;

    final PtzCommand adjusted = _resolvePtzCommand(cmd);

    // Se havia comando diferente em andamento, garante parada prévia
    if (_isPtzMoving && _activePtzCommand != null && _activePtzCommand != adjusted) {
      await _executePtzStop();
    }

    _activePtzCommand = adjusted;
    _activePtzChannel = _selectedChannel;
    _ptzStartTime = DateTime.now();
    _isPtzMoving = true;
    _ptzStopRequested = false;

    // Agenda watchdog de segurança máxima (1.5s) imediatamente, antes de qualquer await
    _ptzWatchdogTimer = Timer(const Duration(milliseconds: 1500), () {
      _stopPtzCommand();
    });

    await client.sendPtz(
      channel: _selectedChannel,
      command: adjusted,
      step: _ptzStepSpeed,
      stop: false,
    );

    // Se o usuário já soltou o botão enquanto o pacote START estava em trânsito,
    // despacha a parada imediatamente
    if (_ptzStopRequested || !_isPtzMoving) {
      await _executePtzStop();
    }
  }

  void _stopPtzCommand() {
    _ptzStopRequested = true;
    _ptzWatchdogTimer?.cancel();
    _ptzWatchdogTimer = null;

    if (!_isPtzMoving && _activePtzCommand == null) {
      return;
    }

    final DateTime? start = _ptzStartTime;
    final int elapsedMs =
        start != null ? DateTime.now().difference(start).inMilliseconds : 999;
    const int minPulseMs = 90; // Passo curto e preciso para cliques rápidos (evita rotação excessiva)

    if (elapsedMs < minPulseMs) {
      final int remaining = minPulseMs - elapsedMs;
      _ptzPulseStopTimer?.cancel();
      _ptzPulseStopTimer = Timer(Duration(milliseconds: remaining), () {
        _executePtzStop();
      });
    } else {
      _executePtzStop();
    }
  }

  Future<void> _executePtzStop() async {
    _ptzWatchdogTimer?.cancel();
    _ptzPulseStopTimer?.cancel();
    _ptzWatchdogTimer = null;
    _ptzPulseStopTimer = null;
    _ptzStopRequested = false;

    final PtzCommand? cmd = _activePtzCommand;
    final int channel =
        _activePtzChannel >= 0 ? _activePtzChannel : _selectedChannel;

    _activePtzCommand = null;
    _isPtzMoving = false;
    _ptzStartTime = null;

    final DvripClient? client = _ptzClient;
    if (cmd == null || client == null || !client.isConnected) {
      return;
    }

    final int speed = _ptzStepSpeed.clamp(1, 8);

    // Parada principal FunSDK (Preset 65535 com velocidade ativa)
    await client.sendPtz(
      channel: channel,
      command: cmd,
      step: speed,
      stop: true,
    );

    // Pulso de reforço imediato para travar o motor da speed dome
    if (client.isConnected) {
      await client.sendPtz(
        channel: channel,
        command: cmd,
        step: speed,
        stop: true,
      );
    }
  }

  Future<void> _sendPresetCommand(PtzCommand cmd, {required int preset}) async {
    final DvripClient? client = _ptzClient;
    if (client == null || !client.isConnected) {
      return;
    }
    await client.sendPtz(
      channel: _selectedChannel,
      command: cmd,
      step: _ptzStepSpeed,
      preset: preset,
      stop: false,
    );
  }

  Future<void> _togglePtzPanInvert() async {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    if (_selectedChannel < 0 || _selectedChannel >= channels.length) return;
    final ChannelEntity ch = channels[_selectedChannel];
    final bool newVal = !ch.isPtzPanInverted;

    final ChannelEntity updatedCh = ch.copyWith(isPtzPanInverted: newVal);
    final List<ChannelEntity> newChannels = List<ChannelEntity>.from(channels);
    newChannels[_selectedChannel] = updatedCh;
    final DeviceEntity updatedDev = _device.copyWith(channels: newChannels);

    setState(() => _device = updatedDev);
    await widget.repository.saveDevice(updatedDev);

    if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newVal
                ? 'Controle horizontal invertido para ${ch.name}'
                : 'Controle horizontal normal para ${ch.name}',
          ),
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _togglePtzTiltInvert() async {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    if (_selectedChannel < 0 || _selectedChannel >= channels.length) return;
    final ChannelEntity ch = channels[_selectedChannel];
    final bool newVal = !ch.isPtzTiltInverted;

    final ChannelEntity updatedCh = ch.copyWith(isPtzTiltInverted: newVal);
    final List<ChannelEntity> newChannels = List<ChannelEntity>.from(channels);
    newChannels[_selectedChannel] = updatedCh;
    final DeviceEntity updatedDev = _device.copyWith(channels: newChannels);

    setState(() => _device = updatedDev);
    await widget.repository.saveDevice(updatedDev);

    if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newVal
                ? 'Controle vertical invertido para ${ch.name}'
                : 'Controle vertical normal para ${ch.name}',
          ),
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _autoDetectPtzInversion(int channelIndex) async {
    final DvripClient? client = _ptzClient;
    if (client == null || !client.isConnected) return;
    final List<ChannelEntity> channels = _device.effectiveChannels;
    if (channelIndex < 0 || channelIndex >= channels.length) return;
    final ChannelEntity ch = channels[channelIndex];

    try {
      final Result<Map<String, dynamic>> res =
          await client.fetchCameraParam(channelIndex);
      if (res is Success<Map<String, dynamic>>) {
        final Map<String, dynamic> data = res.value;
        final String mirror = data['PictureMirror']?.toString() ?? '';
        final String flip = data['PictureFlip']?.toString() ?? '';

        final bool shouldInvertPan = mirror == '0x00000001' || mirror == '1';
        final bool shouldInvertTilt = flip == '0x00000001' || flip == '1';

        if ((shouldInvertPan && !ch.isPtzPanInverted) ||
            (shouldInvertTilt && !ch.isPtzTiltInverted)) {
          final ChannelEntity updatedCh = ch.copyWith(
            isPtzPanInverted: shouldInvertPan || ch.isPtzPanInverted,
            isPtzTiltInverted: shouldInvertTilt || ch.isPtzTiltInverted,
          );
          final List<ChannelEntity> newChannels =
              List<ChannelEntity>.from(channels);
          newChannels[channelIndex] = updatedCh;
          final DeviceEntity updatedDev =
              _device.copyWith(channels: newChannels);
          if (mounted) {
            setState(() => _device = updatedDev);
          }
          await widget.repository.saveDevice(updatedDev);
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _overlayTimer?.cancel();
    if (Platform.isAndroid || Platform.isIOS) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
    }
    _ptzWatchdogTimer?.cancel();
    _ptzPulseStopTimer?.cancel();
    _executePtzStop();
    _talkService.stopTalk();
    NativeAudioService.instance.stopPlayback();
    _bitrateTimer?.cancel();
    _kbpsNotifier.dispose();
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
    _channelScrollController.dispose();
    _bottomScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Orientation orientation = MediaQuery.of(context).orientation;
    final bool isMobile = Platform.isAndroid || Platform.isIOS;
    final bool isLandscapeMobile =
        isMobile && orientation == Orientation.landscape;
    final bool isImmersive = _isFullscreen || isLandscapeMobile;

    if (isMobile) {
      if (isImmersive) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    }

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
    final List<List<int>> pages = _computePages();
    final int totalPages = pages.length;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_isFullscreen) {
            _exitImmersiveMode();
          } else if (_showPtzPanel) {
            _stopPtzCommand();
            setState(() => _showPtzPanel = false);
          } else if (_showTalkPanel) {
            setState(() => _showTalkPanel = false);
          }
        },
        const SingleActivator(LogicalKeyboardKey.f11): _toggleFullscreenMode,
        const SingleActivator(LogicalKeyboardKey.arrowRight):
            _nextPageOrChannel,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): _prevPageOrChannel,
        const SingleActivator(LogicalKeyboardKey.keyM): () {
          setState(() => _isMuted = !_isMuted);
          _applyAudioFocus();
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor:
              isImmersive ? Colors.black : XmeyeColors.background,
          appBar: isImmersive
              ? null
              : AppBar(
              title: Text(
                '${_device.name} - ${activeChannel.codeLabel} (${activeChannel.name})',
              ),
              actions: <Widget>[
                if (_dualLensChannels.isNotEmpty)
                  PopupMenuButton<DualLensMode>(
                    tooltip: 'Modo Câmera Dupla',
                    icon: const Icon(Icons.splitscreen_rounded),
                    initialValue: _dualLensMode,
                    onSelected: (DualLensMode mode) {
                      setState(() {
                        _dualLensMode = mode;
                        _currentPage = _pageIndexForChannel(_selectedChannel);
                      });
                      _syncVisiblePlayers();
                    },
                    itemBuilder: (BuildContext context) =>
                        <PopupMenuEntry<DualLensMode>>[
                      const PopupMenuItem<DualLensMode>(
                        value: DualLensMode.doubleHeight,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.height, size: 18),
                            SizedBox(width: 8),
                            Text('2x Altura (Recomendado)'),
                          ],
                        ),
                      ),
                      const PopupMenuItem<DualLensMode>(
                        value: DualLensMode.splitLenses,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.dashboard_customize_outlined, size: 18),
                            SizedBox(width: 8),
                            Text('Dividir Lentes (2 Telas 16:9)'),
                          ],
                        ),
                      ),
                      const PopupMenuItem<DualLensMode>(
                        value: DualLensMode.naturalFit,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.fit_screen_outlined, size: 18),
                            SizedBox(width: 8),
                            Text('Ajuste Proporcional'),
                          ],
                        ),
                      ),
                    ],
                  ),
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
                  tooltip: _device.kind.settingsTitle,
                  icon: const Icon(Icons.tune),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => NvrSettingsScreen(
                          device: _device,
                          repository: widget.repository,
                          initialChannelIndex: _selectedChannel,
                        ),
                      ),
                    ).then((_) => _initSessionAndChannels());
                  },
                ),
                IconButton(
                  tooltip: 'Tela Cheia',
                  icon: const Icon(Icons.fullscreen),
                  onPressed: _toggleFullscreenMode,
                ),
              ],
            ),
      body: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          if (isImmersive) {
            return _buildImmersiveLandscapeView(
              channels: channels,
              activeChannel: activeChannel,
              activeQuality: activeQuality,
              totalPages: totalPages,
              isLandscapeMobile: isLandscapeMobile,
            );
          }

          // Modo Normal: O contêiner de vídeo adota proporção 16:9 estrita com base na largura da janela.
          // Quando a altura da janela aumenta, o espaço de vídeo NÃO AUMENTA;
          // todo o espaço vertical adicional é transferido para o painel inferior (Expanded).
          final double availableWidth = constraints.maxWidth;
          final double naturalVideoHeight = availableWidth * 9 / 16;
          // Reserva espaço vertical suficiente para que os botões de controle e o carrossel de câmeras
          // fiquem 100% visíveis na tela tanto em desktop maximizado quanto em janelas compactas:
          final double reservedControlsHeight =
              availableWidth >= 900 ? 270.0 : 330.0;
          final double maxVideoHeight =
              (constraints.maxHeight - reservedControlsHeight)
                  .clamp(160.0, double.infinity);
          final double videoHeight =
              naturalVideoHeight.clamp(0.0, maxVideoHeight);

          return Column(
            children: <Widget>[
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
                    ValueListenableBuilder<double>(
                      valueListenable: _kbpsNotifier,
                      builder: (BuildContext context, double kbps, _) {
                        return Text(
                          'DVRIP ${_device.host}:${_device.tcpPort} • '
                          '${_device.isMultiChannel ? 'Canal ${activeChannel.displayNumber}/${_device.channelCount}' : _device.kind.label} • '
                          '${kbps.toStringAsFixed(1)} KB/s',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        );
                      },
                    ),
                    const Spacer(),
                    if (_gridCount > 1 && totalPages > 1) ...<Widget>[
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
                          'Pág ${_currentPage + 1}/$totalPages',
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
                        onPressed: _currentPage < totalPages - 1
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

              SizedBox(
                width: availableWidth,
                height: videoHeight,
                child: Container(
                  color: Colors.black,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: _buildVideoGrid(channels),
                    ),
                  ),
                ),
              ),

              Container(
                width: double.infinity,
                color: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: availableWidth),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: <Widget>[
                        _buildCenterAction(
                          icon: _isMuted
                              ? Icons.volume_off_outlined
                              : Icons.volume_up_outlined,
                          label: _isMuted ? 'Sem Áudio' : 'Áudio Ativo',
                          isActive: !_isMuted,
                          onTap: () {
                            setState(() => _isMuted = !_isMuted);
                            _applyAudioFocus();
                          },
                        ),
                        GestureDetector(
                          onLongPressStart: (_) =>
                              _startTalkSession(handsFree: false),
                          onLongPressEnd: (_) => _stopPushToTalk(),
                          onLongPressCancel: _stopPushToTalk,
                          child: _buildCenterAction(
                            icon: _isTalkActive
                                ? Icons.mic_rounded
                                : Icons.mic_none_rounded,
                            label: _isTalkActive
                                ? 'Falando...'
                                : (_showTalkPanel ? 'Intercom' : 'Falar'),
                            isActive: _isTalkActive || _showTalkPanel,
                            onTap: () {
                              setState(() {
                                _showTalkPanel = !_showTalkPanel;
                                if (_showTalkPanel) {
                                  _showPtzPanel = false;
                                }
                              });
                            },
                          ),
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
                          icon: Icons.control_camera_outlined,
                          label: 'PTZ',
                          isActive: _showPtzPanel,
                          onTap: () {
                            setState(() {
                              _showPtzPanel = !_showPtzPanel;
                              if (_showPtzPanel) {
                                _showTalkPanel = false;
                              }
                            });
                            if (_showPtzPanel) {
                              _autoDetectPtzInversion(_selectedChannel);
                            } else {
                              _stopPtzCommand();
                            }
                          },
                        ),
                        _buildCenterAction(
                          icon: Icons.tune_outlined,
                          label: _device.kind.settingsShortLabel,
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => NvrSettingsScreen(
                                  device: _device,
                                  repository: widget.repository,
                                  initialChannelIndex: _selectedChannel,
                                ),
                              ),
                            ).then((_) => _initSessionAndChannels());
                          },
                        ),
                        _buildCenterAction(
                          icon: Icons.sync_rounded,
                          label: 'Reconectar',
                          onTap: () => _openChannelStream(
                            _selectedChannel,
                            activeQuality,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),

              Expanded(
                child: _showPtzPanel
                    ? _buildPtzConsole()
                    : (_showTalkPanel
                        ? _buildTalkIntercomConsole()
                        : _buildMonitorFunctionGrid(channels)),
              ),
            ],
          );
        },
      ),
    ),
  ),
);
  }

  Widget _buildVideoGrid(List<ChannelEntity> channels) {
    if (_gridCount == 4) {
      final List<int> pageChannels = _visibleChannels();
      final int dualLensChannel = pageChannels.firstWhere(
        (int ch) => _dualLensChannels.contains(ch),
        orElse: () => -1,
      );

      if (dualLensChannel != -1) {
        if (_dualLensMode == DualLensMode.splitLenses) {
          return _buildSplitDualLensGrid(pageChannels, channels, dualLensChannel);
        } else if (_dualLensMode == DualLensMode.doubleHeight) {
          return _buildDualLensAdaptiveGrid(pageChannels, channels, dualLensChannel);
        }
      }
    }

    final int side = switch (_gridCount) {
      1 => 1,
      4 => 2,
      9 => 3,
      16 => 4,
      _ => 2,
    };
    final List<int> pageChannels = _visibleChannels();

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
                  final int channelIdx = cellOffset < pageChannels.length
                      ? pageChannels[cellOffset]
                      : -1;
                  final bool isValidChannel = channelIdx >= 0 &&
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

  /// Constrói mosaico inteligente exibindo EXATAMENTE 3 BLOCOS no modo 4 telas:
  /// - 1 coluna com a câmera de lente dupla (dobro de altura, 100% da altura da coluna)
  /// - 1 coluna empilhando as 2 câmeras normais (cada uma com 50% da altura, proporção nativa 16:9).
  /// Elimina distorções, barras pretas e substitutos vazios ("Sem Canal").
  Widget _buildDualLensAdaptiveGrid(
    List<int> pageChannels,
    List<ChannelEntity> channels,
    int dualLensChannel,
  ) {
    final List<int> others =
        pageChannels.where((int ch) => ch != dualLensChannel).toList();

    // Posiciona a câmera de lente dupla na esquerda ou direita mantendo a ordem numérica
    final bool dualOnLeft = others.isEmpty || dualLensChannel < others[0];

    final Widget dualLensCell = _buildVideoCell(
      channelIdx: dualLensChannel,
      channels: channels,
      isValidChannel: dualLensChannel < _device.channelCount,
      isSelected: dualLensChannel == _selectedChannel,
      isDoubleHeight: true,
    );

    final Widget othersColumn = Column(
      children: others.map((int ch) {
        return Expanded(
          child: _buildVideoCell(
            channelIdx: ch,
            channels: channels,
            isValidChannel: ch < _device.channelCount,
            isSelected: ch == _selectedChannel,
          ),
        );
      }).toList(),
    );

    return Row(
      children: <Widget>[
        Expanded(
          flex: 1,
          child: dualOnLeft ? dualLensCell : othersColumn,
        ),
        Expanded(
          flex: 1,
          child: dualOnLeft ? othersColumn : dualLensCell,
        ),
      ],
    );
  }

  /// Constrói mosaico dividindo a lente dupla em duas células 16:9 limpas (superior e inferior),
  /// compondo exatamente uma grade 2x2 sem células vazias.
  Widget _buildSplitDualLensGrid(
    List<int> pageChannels,
    List<ChannelEntity> channels,
    int dualLensChannel,
  ) {
    final List<int> others =
        pageChannels.where((int ch) => ch != dualLensChannel).toList();

    return Column(
      children: <Widget>[
        Expanded(
          child: Row(
            children: <Widget>[
              Expanded(
                child: others.isNotEmpty
                    ? _buildVideoCell(
                        channelIdx: others[0],
                        channels: channels,
                        isValidChannel: others[0] < _device.channelCount,
                        isSelected: others[0] == _selectedChannel,
                      )
                    : const SizedBox(),
              ),
              Expanded(
                child: _buildVideoCell(
                  channelIdx: dualLensChannel,
                  channels: channels,
                  isValidChannel: dualLensChannel < _device.channelCount,
                  isSelected: dualLensChannel == _selectedChannel,
                  subLens: DualSubLens.top,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: <Widget>[
              Expanded(
                child: others.length > 1
                    ? _buildVideoCell(
                        channelIdx: others[1],
                        channels: channels,
                        isValidChannel: others[1] < _device.channelCount,
                        isSelected: others[1] == _selectedChannel,
                      )
                    : const SizedBox(),
              ),
              Expanded(
                child: _buildVideoCell(
                  channelIdx: dualLensChannel,
                  channels: channels,
                  isValidChannel: dualLensChannel < _device.channelCount,
                  isSelected: dualLensChannel == _selectedChannel,
                  subLens: DualSubLens.bottom,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVideoCell({
    required int channelIdx,
    required List<ChannelEntity> channels,
    required bool isValidChannel,
    required bool isSelected,
    bool isDoubleHeight = false,
    DualSubLens? subLens,
  }) {
    final VideoController? controller = _controllers[channelIdx];
    final ChannelEntity? chEntity =
        (isValidChannel && channelIdx < channels.length)
            ? channels[channelIdx]
            : null;
    final StreamQuality quality =
        _channelQualities[channelIdx] ?? StreamQuality.sdExtra;
    final String? errorMsg = _channelErrors[channelIdx];
    final bool isDualLens = _dualLensChannels.contains(channelIdx);

    final VoidCallback handleTap = isValidChannel
        ? () {
            setState(() => _selectedChannel = channelIdx);
            _applyAudioFocus();
            _toggleOverlayControls();
          }
        : _toggleOverlayControls;
    final VoidCallback? handleDoubleTap =
        isValidChannel ? () => _onCellDoubleTap(channelIdx) : null;

    if (!isValidChannel) {
      return GestureDetector(
        onTap: handleTap,
        child: Container(
          decoration: BoxDecoration(
            color: XmeyeColors.videoCellBg,
            border: Border.all(
              color: Colors.black87,
              width: 0.6,
            ),
          ),
          child: const Center(
            child: Text(
              'Sem Canal',
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          color: XmeyeColors.videoCellBg,
          border: Border.all(
            color: isSelected ? XmeyeColors.onlineBlue : Colors.black87,
            width: isSelected ? 2.0 : 0.6,
          ),
        ),
        child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          SurveillanceZoomViewer(
            key: ValueKey<String>(
              'zoom_ch_${channelIdx}_${subLens?.name ?? 'full'}',
            ),
            enabled: controller != null && errorMsg == null,
            onTap: handleTap,
            onDoubleTapDefault: handleDoubleTap,
            onSwipeLeft: _nextPageOrChannel,
            onSwipeRight: _prevPageOrChannel,
            child: errorMsg != null
                ? Center(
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
                : controller != null
                    ? LayoutBuilder(
                        builder: (BuildContext context, BoxConstraints constraints) {
                          if (subLens != null) {
                            final Alignment alignment = subLens == DualSubLens.top
                                ? Alignment.topCenter
                                : Alignment.bottomCenter;
                            return ClipRect(
                              child: OverflowBox(
                                alignment: alignment,
                                maxHeight: constraints.maxHeight * 2,
                                child: SizedBox(
                                  width: constraints.maxWidth,
                                  height: constraints.maxHeight * 2,
                                  child: Video(
                                    controller: controller,
                                    controls: NoVideoControls,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                            );
                          }

                          return Video(
                            controller: controller,
                            controls: NoVideoControls,
                            fit: BoxFit.contain,
                          );
                        },
                      )
                    : const Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: XmeyeColors.primary,
                        ),
                      ),
          ),
          Positioned(
            left: 6,
            top: 6,
            child: IgnorePointer(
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
                      ? '${chEntity.codeLabel} ${chEntity.name}${subLens != null ? (subLens == DualSubLens.top ? ' (Sup)' : ' (Inf)') : ''}'
                      : 'CH-${channelIdx + 1}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 6,
            top: 6,
            child: IgnorePointer(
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
          ),
          if (isDualLens && subLens == null)
            Positioned(
              left: 6,
              bottom: 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade900.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    isDoubleHeight ? '2 CÂMERAS • 2X ALTURA' : '2 CÂMERAS',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                    ),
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
    final bool isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;

    final List<_MonitorFuncItem> items = <_MonitorFuncItem>[
      _MonitorFuncItem(
        icon: Icons.crop_square_outlined,
        title: '1 Tela',
        isSelected: _gridCount == 1,
        onTap: () => _setGridLayout(1),
      ),
      _MonitorFuncItem(
        icon: Icons.grid_view_outlined,
        title: '4 Telas',
        isSelected: _gridCount == 4,
        onTap: () => _setGridLayout(4),
      ),
      _MonitorFuncItem(
        icon: Icons.grid_on_outlined,
        title: '9 Telas',
        isSelected: _gridCount == 9,
        onTap: () => _setGridLayout(9),
      ),
      _MonitorFuncItem(
        icon: Icons.grid_4x4_outlined,
        title: '16 Telas',
        isSelected: _gridCount == 16,
        onTap: () => _setGridLayout(16),
      ),
      _MonitorFuncItem(
        icon: Icons.history_toggle_off_outlined,
        title: 'Reprodução Remota',
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PlaybackScreen(
                device: _device,
                initialChannelIndex: _selectedChannel,
                repository: widget.repository,
              ),
            ),
          );
        },
      ),
      _MonitorFuncItem(
        icon: _isTalkActive ? Icons.mic_rounded : Icons.record_voice_over_outlined,
        title: _isTalkActive ? 'Falando (Ativo)' : 'Intercom / Falar',
        isSelected: _isTalkActive || _showTalkPanel,
        onTap: () {
          setState(() {
            _showTalkPanel = true;
            _showPtzPanel = false;
          });
        },
      ),
      _MonitorFuncItem(
        icon: Icons.gamepad_outlined,
        title: 'PTZ / Console',
        onTap: () {
          setState(() {
            _showPtzPanel = true;
            _showTalkPanel = false;
          });
          _autoDetectPtzInversion(_selectedChannel);
        },
      ),
      _MonitorFuncItem(
        icon: Icons.high_quality_outlined,
        title: 'Alternar HD / SD',
        onTap: _toggleSelectedQuality,
      ),
    ];

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool isWide = constraints.maxWidth >= 900;
        final int crossAxisCount = isWide ? 8 : 4;
        final double mainAxisExtent = isWide ? 52 : 60;

        return Scrollbar(
          controller: _bottomScrollController,
          thumbVisibility: isDesktop,
          interactive: true,
          thickness: 6,
          radius: const Radius.circular(3),
          child: SingleChildScrollView(
            controller: _bottomScrollController,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: items.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    mainAxisExtent: mainAxisExtent,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 6,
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
                              size: isWide ? 20 : 22,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              item.title,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: isWide ? 10.0 : 10.5,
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
                const SizedBox(height: 8),
                _buildQuickChannelSwitcher(channels),
              ],
            ),
          ),
        );
      },
    );
  }

  void _selectChannel(int channelIndex, {bool expandToSingle = false}) {
    final int total = _device.effectiveChannels.length;
    if (total == 0) {
      return;
    }
    final int safeChannel = channelIndex.clamp(0, total - 1);
    setState(() {
      _selectedChannel = safeChannel;
      if (expandToSingle) {
        if (_gridCount > 1) {
          _previousGridCountBeforeSingle = _gridCount;
        }
        _gridCount = 1;
        _currentPage = safeChannel;
      } else if (_gridCount > 1) {
        _currentPage = _pageIndexForChannel(safeChannel);
      }
    });
    _syncVisiblePlayers();
    _scrollToSelectedChannel(safeChannel);
    if (_showPtzPanel) {
      _autoDetectPtzInversion(safeChannel);
    }
    if (_isTalkActive &&
        _talkTargetMode == TalkTargetMode.ipcChannel &&
        _talkService.activeChannel != safeChannel) {
      final bool wasHandsFree = _isHandsFreeTalk;
      unawaited(
        _endTalkSession().then((_) {
          if (mounted) {
            _startTalkSession(handsFree: wasHandsFree);
          }
        }),
      );
    }
  }

  void _stepChannel(int delta) {
    final int total = _device.effectiveChannels.length;
    if (total <= 1) {
      return;
    }
    final int next = (_selectedChannel + delta) % total;
    final int target = next < 0 ? next + total : next;
    _selectChannel(target);
  }

  void _scrollToSelectedChannel(int channelIndex) {
    if (!_channelScrollController.hasClients) {
      return;
    }
    const double itemWidth = 148.0;
    final double targetOffset = (channelIndex * itemWidth) - 80.0;
    _channelScrollController.animateTo(
      targetOffset.clamp(
        0.0,
        _channelScrollController.position.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  Widget _buildQuickChannelSwitcher(List<ChannelEntity> channels) {
    final bool isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: XmeyeColors.divider, width: 0.8),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Header com título, status e botões de navegação rápida
          Row(
            children: <Widget>[
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: XmeyeColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(
                  Icons.view_carousel_rounded,
                  color: XmeyeColors.primary,
                  size: 15,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'Troca Rápida de Canal',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: XmeyeColors.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: XmeyeColors.background,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${_selectedChannel + 1} de ${channels.length}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: XmeyeColors.textSecondary,
                  ),
                ),
              ),
              if (isDesktop) ...<Widget>[
                const SizedBox(width: 8),
                Text(
                  '• Role com a rodinha do mouse ou arraste',
                  style: TextStyle(
                    fontSize: 10,
                    color: Colors.grey.shade500,
                  ),
                ),
              ],
              const Spacer(),
              // Botão Canal Anterior
              IconButton(
                tooltip: 'Canal Anterior (Passo)',
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: () => _stepChannel(-1),
              ),
              // Botão Próximo Canal
              IconButton(
                tooltip: 'Próximo Canal (Passo)',
                icon: const Icon(Icons.chevron_right_rounded, size: 20),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: () => _stepChannel(1),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Carrossel Horizontal de Cards de Câmeras com Scroll do Mouse e Scrollbar no Desktop
          Listener(
            onPointerSignal: (PointerSignalEvent event) {
              if (event is PointerScrollEvent &&
                  _channelScrollController.hasClients) {
                final double delta = event.scrollDelta.dy != 0
                    ? event.scrollDelta.dy
                    : event.scrollDelta.dx;
                if (delta != 0) {
                  final double target = (_channelScrollController.offset + delta)
                      .clamp(
                        0.0,
                        _channelScrollController.position.maxScrollExtent,
                      );
                  _channelScrollController.jumpTo(target);
                }
              }
            },
            child: SizedBox(
              height: isDesktop ? 78 : 66,
              child: isDesktop
                  ? Scrollbar(
                      controller: _channelScrollController,
                      thumbVisibility: true,
                      interactive: true,
                      thickness: 5,
                      radius: const Radius.circular(3),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10.0),
                        child: _buildQuickChannelCarousel(channels),
                      ),
                    )
                  : ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: _buildQuickChannelCarousel(channels),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickChannelCarousel(List<ChannelEntity> channels) {
    return ListView.separated(
                    controller: _channelScrollController,
                    scrollDirection: Axis.horizontal,
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: channels.length,
                    separatorBuilder: (BuildContext context, int index) =>
                        const SizedBox(width: 8),
                    itemBuilder: (BuildContext context, int index) {
                      final ChannelEntity ch = channels[index];
                      final bool isSelected = ch.index == _selectedChannel;
                      final bool isDualLens =
                          _dualLensChannels.contains(ch.index) ||
                              ch.isDualLens;
                      final bool isStreaming = _players[ch.index] != null;

                      return InkWell(
                        onTap: () => _selectChannel(ch.index),
                        onDoubleTap: () =>
                            _selectChannel(ch.index, expandToSingle: true),
                        borderRadius: BorderRadius.circular(8),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: 136,
                          padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? XmeyeColors.primary.withValues(alpha: 0.1)
                                : const Color(0xFFF8F9FA),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected
                                  ? XmeyeColors.primary
                                  : Colors.black12,
                              width: isSelected ? 2.0 : 1.0,
                            ),
                            boxShadow: isSelected
                                ? <BoxShadow>[
                                    BoxShadow(
                                      color: XmeyeColors.primary
                                          .withValues(alpha: 0.2),
                                      blurRadius: 4,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? XmeyeColors.primary
                                          : Colors.grey.shade700,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text(
                                      ch.codeLabel,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  const Spacer(),
                                  if (isDualLens) ...<Widget>[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFF9800),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                      child: const Text(
                                        '2 LENTES',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 8,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  if (isStreaming)
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: XmeyeColors.onlineGreen,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                ch.name.isNotEmpty
                                    ? ch.name
                                    : 'Câmera ${ch.displayNumber}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                  color: isSelected
                                      ? XmeyeColors.primary
                                      : XmeyeColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isSelected
                                    ? (_gridCount == 1
                                        ? 'Ao Vivo (1 Tela)'
                                        : 'Focado na Grade')
                                    : 'Toque p/ alternar',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  color: isSelected
                                      ? XmeyeColors.primary
                                      : XmeyeColors.textSecondary,
                                  fontWeight: isSelected
                                      ? FontWeight.w500
                                      : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
  }

  Widget _buildPtzConsole() {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    final ChannelEntity currentChannel = _selectedChannel < channels.length
        ? channels[_selectedChannel]
        : ChannelEntity(index: _selectedChannel, name: 'Canal ${_selectedChannel + 1}');

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SingleChildScrollView(
        child: Column(
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(Icons.control_camera, color: XmeyeColors.primary),
                    const SizedBox(width: 8),
                    Text(
                      'Console PTZ — ${currentChannel.codeLabel} (${currentChannel.name})',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    FilterChip(
                      avatar: Icon(
                        Icons.swap_horiz,
                        size: 16,
                        color: currentChannel.isPtzPanInverted
                            ? XmeyeColors.primary
                            : XmeyeColors.textSecondary,
                      ),
                      label: Text(
                        'Inverter E/D',
                        style: TextStyle(
                          fontSize: 12,
                          color: currentChannel.isPtzPanInverted
                              ? XmeyeColors.primary
                              : XmeyeColors.textPrimary,
                          fontWeight: currentChannel.isPtzPanInverted
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                      selected: currentChannel.isPtzPanInverted,
                      selectedColor: XmeyeColors.primary.withValues(alpha: 0.15),
                      checkmarkColor: XmeyeColors.primary,
                      onSelected: (_) => _togglePtzPanInvert(),
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      avatar: Icon(
                        Icons.swap_vert,
                        size: 16,
                        color: currentChannel.isPtzTiltInverted
                            ? XmeyeColors.primary
                            : XmeyeColors.textSecondary,
                      ),
                      label: Text(
                        'Inverter C/B',
                        style: TextStyle(
                          fontSize: 12,
                          color: currentChannel.isPtzTiltInverted
                              ? XmeyeColors.primary
                              : XmeyeColors.textPrimary,
                          fontWeight: currentChannel.isPtzTiltInverted
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                      selected: currentChannel.isPtzTiltInverted,
                      selectedColor: XmeyeColors.primary.withValues(alpha: 0.15),
                      checkmarkColor: XmeyeColors.primary,
                      onSelected: (_) => _togglePtzTiltInvert(),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: () {
                        _stopPtzCommand();
                        setState(() => _showPtzPanel = false);
                      },
                      icon: const Icon(Icons.close, size: 18),
                      label: const Text('Voltar ao Menu'),
                    ),
                  ],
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
                      _ptzDirButton(Icons.north_west_rounded, PtzCommand.directionLeftUp),
                      _ptzDirButton(Icons.north_rounded, PtzCommand.directionUp),
                      _ptzDirButton(Icons.north_east_rounded, PtzCommand.directionRightUp),
                      _ptzDirButton(Icons.west_rounded, PtzCommand.directionLeft),
                      Center(
                        child: Icon(
                          _isPtzMoving ? Icons.autorenew_rounded : Icons.videocam_outlined,
                          color: _isPtzMoving ? XmeyeColors.recordMotion : XmeyeColors.primary,
                        ),
                      ),
                      _ptzDirButton(Icons.east_rounded, PtzCommand.directionRight),
                      _ptzDirButton(Icons.south_west_rounded, PtzCommand.directionLeftDown),
                      _ptzDirButton(Icons.south_rounded, PtzCommand.directionDown),
                      _ptzDirButton(Icons.south_east_rounded, PtzCommand.directionRightDown),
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
                            onPressed: () => _sendPresetCommand(
                              PtzCommand.gotoPreset,
                              preset: _presetNumber,
                            ),
                            child: const Text('Ir'),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: () => _sendPresetCommand(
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
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _startPtzCommand(command),
      onPointerUp: (_) => _stopPtzCommand(),
      onPointerCancel: (_) => _stopPtzCommand(),
      child: Container(
        decoration: BoxDecoration(
          color: XmeyeColors.background,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 20, color: XmeyeColors.textPrimary),
      ),
    );
  }

  Widget _ptzHoldChip(String label, PtzCommand command) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _startPtzCommand(command),
      onPointerUp: (_) => _stopPtzCommand(),
      onPointerCancel: (_) => _stopPtzCommand(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: XmeyeColors.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
        ),
        alignment: Alignment.center,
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

  void _toggleFullscreenMode() {
    final bool next = !_isFullscreen;
    final bool isMobile = Platform.isAndroid || Platform.isIOS;
    if (isMobile && next) {
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
      });
    } else if (isMobile && !next) {
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
      });
    }
    setState(() {
      _isFullscreen = next;
      if (!_isFullscreen) {
        _showPtzOverlay = false;
      }
    });
  }

  void _exitImmersiveMode() {
    final bool isMobile = Platform.isAndroid || Platform.isIOS;
    if (isMobile) {
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
      });
    }
    setState(() {
      _isFullscreen = false;
      _showPtzOverlay = false;
    });
  }

  void _toggleOverlayControls() {
    setState(() {
      _showOverlayControls = !_showOverlayControls;
    });
    if (_showOverlayControls) {
      _resetOverlayTimer();
    } else {
      _overlayTimer?.cancel();
    }
  }

  void _resetOverlayTimer() {
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _showOverlayControls && !_showPtzOverlay) {
        setState(() {
          _showOverlayControls = false;
        });
      }
    });
  }

  void _nextPageOrChannel() {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    if (channels.isEmpty) {
      return;
    }
    if (_gridCount == 1) {
      _stepChannel(1);
    } else {
      final List<List<int>> pages = _computePages();
      if (pages.isEmpty) {
        return;
      }
      final int totalPages = pages.length;
      setState(() {
        _currentPage = (_currentPage + 1) % totalPages;
      });
      _syncVisiblePlayers();
    }
  }

  void _prevPageOrChannel() {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    if (channels.isEmpty) {
      return;
    }
    if (_gridCount == 1) {
      _stepChannel(-1);
    } else {
      final List<List<int>> pages = _computePages();
      if (pages.isEmpty) {
        return;
      }
      final int totalPages = pages.length;
      setState(() {
        _currentPage = (_currentPage - 1 + totalPages) % totalPages;
      });
      _syncVisiblePlayers();
    }
  }

  Widget _buildImmersiveLandscapeView({
    required List<ChannelEntity> channels,
    required ChannelEntity activeChannel,
    required StreamQuality activeQuality,
    required int totalPages,
    required bool isLandscapeMobile,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _toggleOverlayControls,
      child: Container(
        color: Colors.black,
        width: double.infinity,
        height: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // 1. Proporção 16:9 estrita de vigilância com BoxFit.contain
            Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _buildVideoGrid(channels),
              ),
            ),

            // 2. Overlays de controle com show/hide no toque
            if (_showOverlayControls) ...<Widget>[
              // Top-Left: Botão Voltar (Sair de Tela Cheia / Voltar ao Modo Retrato)
              Positioned(
                top: MediaQuery.of(context).padding.top + 12,
                left: MediaQuery.of(context).padding.left + 16,
                child: _buildOverlayCircleButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  tooltip: isLandscapeMobile
                      ? 'Voltar ao Modo Retrato'
                      : 'Sair de Tela Cheia',
                  onTap: _exitImmersiveMode,
                ),
              ),

              // Top-Right: Informações OSD e Bitrate
              Positioned(
                top: MediaQuery.of(context).padding.top + 12,
                right: MediaQuery.of(context).padding.right + 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white24, width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(
                        Icons.fiber_manual_record,
                        color: XmeyeColors.onlineGreen,
                        size: 9,
                      ),
                      const SizedBox(width: 6),
                      ValueListenableBuilder<double>(
                        valueListenable: _kbpsNotifier,
                        builder: (BuildContext context, double kbps, _) {
                          return Text(
                            _gridCount == 1
                                ? 'CH-${activeChannel.displayNumber} • ${kbps.toStringAsFixed(1)} KB/s'
                                : 'Pág ${_currentPage + 1}/$totalPages • $_gridCount Telas • ${kbps.toStringAsFixed(1)} KB/s',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom-Left: Identificação da Câmera (Fiel ao XMeye Pro Oficial)
              Positioned(
                bottom: MediaQuery.of(context).padding.bottom + 16,
                left: MediaQuery.of(context).padding.left + 20,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white24, width: 0.8),
                  ),
                  child: Text(
                    _gridCount == 1
                        ? (activeChannel.name.isNotEmpty
                            ? activeChannel.name
                            : activeChannel.codeLabel)
                        : 'Mosaico $_gridCount Telas (${activeChannel.name})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      shadows: <Shadow>[
                        Shadow(color: Colors.black87, blurRadius: 4),
                      ],
                    ),
                  ),
                ),
              ),

              // Right-Side: Coluna Vertical Flutuante de Ações
              Positioned(
                top: 0,
                bottom: 0,
                right: MediaQuery.of(context).padding.right + 16,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      // Alternar HD / SD
                      _buildFloatingActionButton(
                        tooltip: 'Alternar HD / SD',
                        onTap: _toggleSelectedQuality,
                        child: Text(
                          activeQuality.label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),

                      // Snapshot
                      _buildFloatingActionButton(
                        tooltip: 'Capturar Foto',
                        onTap: _captureSnapshot,
                        child: const Icon(
                          Icons.camera_alt_outlined,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),

                       // Áudio
                      _buildFloatingActionButton(
                        tooltip: _isMuted ? 'Ativar Áudio' : 'Desativar Áudio',
                        isActive: !_isMuted,
                        onTap: () {
                          setState(() => _isMuted = !_isMuted);
                          _applyAudioFocus();
                        },
                        child: Icon(
                          _isMuted
                              ? Icons.volume_off_outlined
                              : Icons.volume_up_outlined,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),

                      // Falar / Intercomunicador Bidirecional (Toque = Mãos Livres, Segurar = Push-to-Talk)
                      GestureDetector(
                        onLongPressStart: (_) {
                          _resetOverlayTimer();
                          _startTalkSession(handsFree: false);
                        },
                        onLongPressEnd: (_) => _stopPushToTalk(),
                        onLongPressCancel: _stopPushToTalk,
                        child: _buildFloatingActionButton(
                          tooltip: _isTalkActive
                              ? 'Encerrar Intercomunicador'
                              : 'Falar na Câmera (Toque ou Segure)',
                          isActive: _isTalkActive,
                          onTap: _toggleHandsFreeTalk,
                          child: Icon(
                            _isTalkActive
                                ? Icons.mic_rounded
                                : Icons.mic_none_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ),

                      // Toggle Joystick PTZ
                      _buildFloatingActionButton(
                        tooltip: 'Controle PTZ',
                        isActive: _showPtzOverlay,
                        onTap: () {
                          setState(() => _showPtzOverlay = !_showPtzOverlay);
                          _resetOverlayTimer();
                        },
                        child: const Icon(
                          Icons.control_camera_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),

                      // Mosaico 1/4 telas
                      _buildFloatingActionButton(
                        tooltip: _gridCount == 1 ? 'Mosaico 4 Telas' : '1 Tela',
                        onTap: () {
                          setState(() {
                            if (_gridCount == 1) {
                              _previousGridCountBeforeSingle = _gridCount;
                              _gridCount = 4;
                              _currentPage = _pageIndexForChannel(_selectedChannel);
                            } else {
                              _previousGridCountBeforeSingle = _gridCount;
                              _gridCount = 1;
                              _currentPage = _selectedChannel;
                            }
                          });
                          _syncVisiblePlayers();
                        },
                        child: Icon(
                          _gridCount == 1
                              ? Icons.grid_view_rounded
                              : Icons.crop_square_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],

            // Left-Side: Joystick PTZ Flutuante
            if (_showPtzOverlay)
              Positioned(
                left: MediaQuery.of(context).padding.left + 24,
                top: 0,
                bottom: 0,
                child: Center(
                  child: _buildFloatingPtzJoystick(),
                ),
              ),

            // Top-Center: Indicador Flutuante de Transmissão de Voz (Intercom Ativo)
            if (_isTalkActive || _isTalkConnecting)
              Positioned(
                top: MediaQuery.of(context).padding.top + 12,
                left: 0,
                right: 0,
                child: Center(
                  child: GestureDetector(
                    onTap: _endTalkSession,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: XmeyeColors.recordAlarm.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(color: Colors.black54, blurRadius: 8),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(
                            Icons.mic_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _isTalkConnecting
                                ? 'Conectando Intercom CH-${activeChannel.displayNumber}...'
                                : 'Transmitindo Voz CH-${activeChannel.displayNumber} (Toque p/ parar)',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingPtzJoystick() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 144,
          height: 144,
          decoration: BoxDecoration(
            color: Colors.black54,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white30, width: 1.5),
            boxShadow: const <BoxShadow>[
              BoxShadow(color: Colors.black45, blurRadius: 10),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              // Anel guia interno
              Container(
                width: 110,
                height: 110,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white12, width: 1),
                ),
              ),

              // Cima
              Positioned(
                top: 4,
                child: _buildJoystickArrow(
                  icon: Icons.arrow_drop_up_rounded,
                  command: PtzCommand.directionUp,
                ),
              ),

              // Baixo
              Positioned(
                bottom: 4,
                child: _buildJoystickArrow(
                  icon: Icons.arrow_drop_down_rounded,
                  command: PtzCommand.directionDown,
                ),
              ),

              // Esquerda
              Positioned(
                left: 4,
                child: _buildJoystickArrow(
                  icon: Icons.arrow_left_rounded,
                  command: PtzCommand.directionLeft,
                ),
              ),

              // Direita
              Positioned(
                right: 4,
                child: _buildJoystickArrow(
                  icon: Icons.arrow_right_rounded,
                  command: PtzCommand.directionRight,
                ),
              ),

              // Manopla central com efeito visual moderno
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: XmeyeColors.primary,
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(color: Colors.black38, blurRadius: 4),
                  ],
                ),
                child: const Icon(
                  Icons.pan_tool_alt_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _startPtzCommand(PtzCommand.zoomWide),
              onTapUp: (_) => _stopPtzCommand(),
              onTapCancel: () => _stopPtzCommand(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24, width: 0.8),
                ),
                child: const Text(
                  'Zoom -',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _startPtzCommand(PtzCommand.zoomTile),
              onTapUp: (_) => _stopPtzCommand(),
              onTapCancel: () => _stopPtzCommand(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24, width: 0.8),
                ),
                child: const Text(
                  'Zoom +',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTalkIntercomConsole() {
    final List<ChannelEntity> channels = _device.effectiveChannels;
    final ChannelEntity currentChannel = _selectedChannel < channels.length
        ? channels[_selectedChannel]
        : ChannelEntity(
            index: _selectedChannel,
            name: 'Canal ${_selectedChannel + 1}',
          );

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      _isTalkActive
                          ? Icons.record_voice_over_rounded
                          : Icons.mic_external_on_outlined,
                      color: _isTalkActive
                          ? XmeyeColors.recordAlarm
                          : XmeyeColors.primary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Áudio Bidirecional (OPTalk) — ${currentChannel.codeLabel} (${currentChannel.name})',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                TextButton.icon(
                  onPressed: () {
                    setState(() => _showTalkPanel = false);
                  },
                  icon: const Icon(Icons.close, size: 18),
                  label: const Text('Voltar ao Menu'),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Seletor de Destino do Intercomunicador (Câmera IPC / Gravador NVR / Broadcast)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: <Widget>[
                ChoiceChip(
                  avatar: const Icon(Icons.videocam_outlined, size: 16),
                  label: Text('Câmera (${currentChannel.codeLabel})'),
                  selected: _talkTargetMode == TalkTargetMode.ipcChannel,
                  onSelected: (bool sel) async {
                    if (!sel || _talkTargetMode == TalkTargetMode.ipcChannel) {
                      return;
                    }
                    final bool wasActive = _isTalkActive;
                    if (wasActive) {
                      await _endTalkSession();
                    }
                    setState(() => _talkTargetMode = TalkTargetMode.ipcChannel);
                    if (wasActive) {
                      await _startTalkSession(handsFree: _isHandsFreeTalk);
                    }
                  },
                ),
                ChoiceChip(
                  avatar: const Icon(Icons.dns_outlined, size: 16),
                  label: const Text('Saída do NVR'),
                  selected: _talkTargetMode == TalkTargetMode.nvrDevice,
                  onSelected: (bool sel) async {
                    if (!sel || _talkTargetMode == TalkTargetMode.nvrDevice) {
                      return;
                    }
                    final bool wasActive = _isTalkActive;
                    if (wasActive) {
                      await _endTalkSession();
                    }
                    setState(() => _talkTargetMode = TalkTargetMode.nvrDevice);
                    if (wasActive) {
                      await _startTalkSession(handsFree: _isHandsFreeTalk);
                    }
                  },
                ),
                ChoiceChip(
                  avatar: const Icon(Icons.campaign_outlined, size: 16),
                  label: const Text('Broadcast (Todas)'),
                  selected: _talkTargetMode == TalkTargetMode.broadcast,
                  onSelected: (bool sel) async {
                    if (!sel || _talkTargetMode == TalkTargetMode.broadcast) {
                      return;
                    }
                    final bool wasActive = _isTalkActive;
                    if (wasActive) {
                      await _endTalkSession();
                    }
                    setState(() => _talkTargetMode = TalkTargetMode.broadcast);
                    if (wasActive) {
                      await _startTalkSession(handsFree: _isHandsFreeTalk);
                    }
                  },
                ),
              ],
            ),
            // Seletor rápido de câmera quando o destino é Câmera IPC
            if (_talkTargetMode == TalkTargetMode.ipcChannel &&
                channels.length > 1) ...<Widget>[
              const SizedBox(height: 8),
              SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: channels.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (BuildContext context, int index) {
                    final ChannelEntity ch = channels[index];
                    final bool isSel = ch.index == _selectedChannel;
                    return ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${ch.codeLabel}${ch.name.isNotEmpty ? " • ${ch.name}" : ""}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight:
                              isSel ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      selected: isSel,
                      onSelected: (bool sel) {
                        if (sel) {
                          _selectChannel(ch.index);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 12),

            // Botão Principal Push-to-Talk / Toque para Falar + Alternador Mãos Livres e Medidor de Nível de Voz
            Wrap(
              spacing: 20,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                // Botão circular interativo: Clique para ligar/desligar ou Segure para falar
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) {
                    if (_isTalkActive) {
                      _talkPointerDownAt = null;
                      _endTalkSession();
                      return;
                    }
                    _talkPointerDownAt = DateTime.now();
                    _startTalkSession(handsFree: false);
                  },
                  onPointerUp: (_) {
                    final DateTime? downAt = _talkPointerDownAt;
                    _talkPointerDownAt = null;
                    if (downAt == null) {
                      return;
                    }
                    final Duration held = DateTime.now().difference(downAt);
                    if (held < const Duration(milliseconds: 400)) {
                      // Clique rápido (< 400ms): ativa modo contínuo (Mãos Livres) igual ao XMEye Pro
                      setState(() {
                        _isHandsFreeTalk = true;
                        _pendingPushToTalkRelease = false;
                      });
                    } else if (!_isHandsFreeTalk) {
                      _stopPushToTalk();
                    }
                  },
                  onPointerCancel: (_) {
                    _talkPointerDownAt = null;
                    if (!_isHandsFreeTalk) {
                      _stopPushToTalk();
                    }
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _isTalkActive
                          ? XmeyeColors.recordAlarm
                          : (_isTalkConnecting
                              ? XmeyeColors.recordMotion
                              : XmeyeColors.primary),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: (_isTalkActive
                                  ? XmeyeColors.recordAlarm
                                  : XmeyeColors.primary)
                              .withValues(alpha: _isTalkActive ? 0.45 : 0.25),
                          blurRadius: _isTalkActive ? 18 : 8,
                          spreadRadius: _isTalkActive ? 3 : 0,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(
                          _isTalkActive
                              ? Icons.mic_rounded
                              : Icons.mic_none_rounded,
                          color: Colors.white,
                          size: 38,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _isTalkConnecting
                              ? 'Conectando...'
                              : (_isTalkActive
                                  ? 'Toque p/ Parar'
                                  : 'Toque ou Segure'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Painel lateral de controle contínuo (Mãos Livres) + Medidor de Voz G.711A
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ValueListenableBuilder<double>(
                        valueListenable: _talkService.micLevelNotifier,
                        builder: (BuildContext context, double level, _) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: <Widget>[
                                  Text(
                                    _isTalkActive
                                        ? 'Transmitindo G.711A (8kHz Mono)'
                                        : 'Pronto para falar na câmera',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _isTalkActive
                                          ? XmeyeColors.recordAlarm
                                          : XmeyeColors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    '${(level * 100).round()}%',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: XmeyeColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: _isTalkActive ? level.clamp(0.04, 1.0) : 0.0,
                                  minHeight: 8,
                                  backgroundColor: XmeyeColors.background,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    level > 0.7
                                        ? XmeyeColors.recordAlarm
                                        : XmeyeColors.onlineGreen,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: _toggleHandsFreeTalk,
                              icon: Icon(
                                _isTalkActive && _isHandsFreeTalk
                                    ? Icons.stop_circle_outlined
                                    : Icons.headset_mic_outlined,
                                size: 18,
                              ),
                              label: Text(
                                _isTalkActive && _isHandsFreeTalk
                                    ? 'Desligar Mãos Livres'
                                    : 'Modo Mãos Livres (Contínuo)',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Dica: Você também pode segurar o botão "Falar" na barra rápida acima.',
                        style: TextStyle(
                          fontSize: 11,
                          color: XmeyeColors.textSecondary,
                        ),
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

  Widget _buildJoystickArrow({
    required IconData icon,
    required PtzCommand command,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _startPtzCommand(command),
      onTapUp: (_) => _stopPtzCommand(),
      onTapCancel: () => _stopPtzCommand(),
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 36),
      ),
    );
  }

  Widget _buildFloatingActionButton({
    required Widget child,
    required VoidCallback onTap,
    String? tooltip,
    bool isActive = false,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Tooltip(
        message: tooltip ?? '',
        child: Material(
          color: isActive ? XmeyeColors.primary : Colors.black45,
          shape: CircleBorder(
            side: BorderSide(
              color: isActive ? Colors.white : Colors.white38,
              width: 1.2,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              _resetOverlayTimer();
              onTap();
            },
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(child: child),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOverlayCircleButton({
    required IconData icon,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: Colors.black45,
        shape: const CircleBorder(
          side: BorderSide(color: Colors.white30, width: 1.0),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: Icon(icon, color: Colors.white, size: 20),
            ),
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
