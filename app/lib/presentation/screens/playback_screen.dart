import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../data/network/native_audio_service.dart';
import '../../data/network/rtsp_url_builder.dart';
import '../../data/repositories/local_device_repository.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';
import '../widgets/playback_timeline_logic.dart';
import '../widgets/surveillance_zoom_viewer.dart';

/// Níveis de zoom interativos da linha do tempo, inspirados no XMeye Pro (`PlayBackByTimeFragment`).
enum TimelineZoomLevel {
  zoom24h(Duration(hours: 24), '24h', 360, 60),
  zoom12h(Duration(hours: 12), '12h', 120, 30),
  zoom4h(Duration(hours: 4), '4h', 60, 15),
  zoom1h(Duration(hours: 1), '1h', 15, 5),
  zoom30m(Duration(minutes: 30), '30m', 5, 1),
  zoom10m(Duration(minutes: 10), '10m', 2, 0.5);

  final Duration duration;
  final String label;
  final double majorIntervalMinutes;
  final double minorIntervalMinutes;

  const TimelineZoomLevel(
    this.duration,
    this.label,
    this.majorIntervalMinutes,
    this.minorIntervalMinutes,
  );
}

/// Tela profissional de reprodução remota de gravações do NVR.
/// Implementa sincronização em tempo real do relógio do evento (OSD),
/// linha do tempo com zoom contínuo em modo pinça (2 dedos) e arraste (1 dedo),
/// suporte a modo tela cheia / paisagem imersivo e reprodução de áudio G.711A.
class PlaybackScreen extends StatefulWidget {
  final DeviceEntity device;
  final int initialChannelIndex;
  final IDeviceRepository? repository;
  final VoidCallback? onSnapshotsChanged;

  const PlaybackScreen({
    super.key,
    required this.device,
    this.initialChannelIndex = 0,
    this.repository,
    this.onSnapshotsChanged,
  });

  @override
  State<PlaybackScreen> createState() => _PlaybackScreenState();
}

class _PlaybackScreenState extends State<PlaybackScreen> {
  static const double _minZoomSeconds = 300.0; // 5 minutos (zoom máximo)
  static const double _maxZoomSeconds = 86400.0; // 24 horas (visão do dia todo)

  late final Player _player;
  late final VideoController _videoController;
  final PlaybackProxyServer _proxyServer = PlaybackProxyServer();

  AppSettingsEntity _settings = const AppSettingsEntity();
  late int _selectedChannel;
  DateTime _selectedDate = DateTime.now();
  List<RecordingSegment> _segments = const <RecordingSegment>[];
  RecordingSegment? _activeSegment;

  DateTime _streamStartTime = DateTime.now();
  DateTime _currentEventTime = DateTime.now();
  DateTime _needleTime = DateTime.now();
  late final ValueNotifier<DateTime> _eventTimeNotifier;
  late final ValueNotifier<DateTime> _needleTimeNotifier;

  TimelineZoomLevel _zoomLevel = TimelineZoomLevel.zoom1h;
  double _visibleDurationSeconds = TimelineZoomLevel.zoom1h.duration.inSeconds.toDouble();
  double _scaleStartDurationSeconds = TimelineZoomLevel.zoom1h.duration.inSeconds.toDouble();
  bool _isScrubbing = false;
  bool _isPinchingTimeline = false;
  bool _hadMultiTouchInGesture = false;
  bool _isSeekPending = false;
  bool _hasNewStreamResetPos = false;
  int _playGeneration = 0;
  Timer? _seekDebounceTimer;

  double _gestureStartLocalX = 0.0;
  double _gestureTotalTravelPx = 0.0;
  DateTime _gestureStartNeedleTime = DateTime.now();
  final Stopwatch _gestureStopwatch = Stopwatch();
  final List<({int elapsedMs, DateTime time})> _scrubHistory =
      <({int elapsedMs, DateTime time})>[];

  bool _isLoadingFiles = false;
  bool _isStartingStream = false;
  bool _isPlaying = true;
  bool _isMuted = false;
  bool _isFullscreen = false;
  bool _showFullscreenHud = true;
  double _playbackSpeed = 1.0;
  int _filterTypeIndex = 0; // 0 = Todos, 1 = Movimento, 2 = Contínuo, 3 = Alarme
  String? _errorMessage;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<bool>? _playingSub;

  @override
  void initState() {
    super.initState();
    _selectedChannel = widget.initialChannelIndex.clamp(
      0,
      math.max(0, widget.device.channelCount - 1),
    );
    _eventTimeNotifier = ValueNotifier<DateTime>(_currentEventTime);
    _needleTimeNotifier = ValueNotifier<DateTime>(_needleTime);
    _player = Player();
    _videoController = VideoController(_player);

    _positionSub = _player.stream.position.listen((Duration pos) {
      if (!mounted ||
          _isScrubbing ||
          _isPinchingTimeline ||
          _isSeekPending ||
          _isStartingStream ||
          _activeSegment == null) {
        return;
      }
      if (!_hasNewStreamResetPos) {
        // Ignora posições residuais do stream anterior até que o novo stream inicie próximo de 0s
        if (pos.inSeconds <= 3) {
          _hasNewStreamResetPos = true;
        } else {
          return;
        }
      }
      final DateTime eventTime = _streamStartTime.add(pos);
      _currentEventTime = eventTime;
      _needleTime = eventTime;
      _eventTimeNotifier.value = eventTime;
      _needleTimeNotifier.value = eventTime;
    });

    _completedSub = _player.stream.completed.listen((bool completed) {
      if (completed && mounted) {
        _playNextSegment();
      }
    });

    _playingSub = _player.stream.playing.listen((bool playing) {
      if (mounted && _isPlaying != playing) {
        setState(() => _isPlaying = playing);
      }
    });

    _initSettingsAndQuery();
  }

  TimelineZoomLevel _mapZoomOption(PlaybackZoomOption option) {
    switch (option) {
      case PlaybackZoomOption.zoom24h:
        return TimelineZoomLevel.zoom24h;
      case PlaybackZoomOption.zoom12h:
        return TimelineZoomLevel.zoom12h;
      case PlaybackZoomOption.zoom4h:
        return TimelineZoomLevel.zoom4h;
      case PlaybackZoomOption.zoom1h:
        return TimelineZoomLevel.zoom1h;
      case PlaybackZoomOption.zoom30m:
        return TimelineZoomLevel.zoom30m;
      case PlaybackZoomOption.zoom10m:
        return TimelineZoomLevel.zoom10m;
    }
  }

  TimelineZoomLevel _closestZoomPreset(double durationSeconds) {
    TimelineZoomLevel closest = TimelineZoomLevel.zoom1h;
    double minDiff = double.infinity;
    for (final TimelineZoomLevel level in TimelineZoomLevel.values) {
      final double diff = (level.duration.inSeconds - durationSeconds).abs();
      if (diff < minDiff) {
        minDiff = diff;
        closest = level;
      }
    }
    return closest;
  }

  String _formatZoomWindowLabel(double seconds) {
    final int mins = (seconds / 60.0).round();
    if (mins >= 60) {
      final double hours = mins / 60.0;
      if ((hours - hours.roundToDouble()).abs() < 0.1) {
        return '${hours.round()}h';
      }
      return '${hours.toStringAsFixed(1)}h';
    }
    return '$mins min';
  }

  Future<void> _initSettingsAndQuery() async {
    if (widget.repository != null) {
      final AppSettingsEntity loaded = await widget.repository!.loadSettings();
      if (!mounted) {
        return;
      }
      final TimelineZoomLevel initialZoom = _mapZoomOption(loaded.defaultPlaybackZoom);
      setState(() {
        _settings = loaded;
        _zoomLevel = initialZoom;
        _visibleDurationSeconds = initialZoom.duration.inSeconds.toDouble();
        _filterTypeIndex = loaded.defaultPlaybackFilter.clamp(0, 2);
        _isMuted = !loaded.autoAudioOnSelect;
        _proxyServer.isAudioEnabled = !_isMuted;
      });
      await _player.setVolume(_isMuted ? 0.0 : 100.0);
    }
    if (mounted) {
      await _queryFilesForDate();
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid || Platform.isIOS) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
    }
    _seekDebounceTimer?.cancel();
    _positionSub?.cancel();
    _completedSub?.cancel();
    _playingSub?.cancel();
    _eventTimeNotifier.dispose();
    _needleTimeNotifier.dispose();
    NativeAudioService.instance.stopPlayback();
    _proxyServer.stop();
    _player.dispose();
    super.dispose();
  }

  Future<void> _queryFilesForDate() async {
    setState(() {
      _isLoadingFiles = true;
      _errorMessage = null;
    });

    final Duration timeout = Duration(
      seconds: _settings.dvripTimeoutSeconds.clamp(2, 30),
    );
    final Duration keepAlive = Duration(
      seconds: _settings.keepAliveSeconds.clamp(5, 120),
    );

    final DvripClient client = DvripClient(
      host: widget.device.host,
      port: widget.device.tcpPort,
      timeout: timeout,
      keepAliveInterval: keepAlive,
    );
    final loginRes = await client.loginAndFetchInfo(
      username: widget.device.username,
      password: widget.device.password,
    );

    if (loginRes.isFailure) {
      await client.close();
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoadingFiles = false;
        _errorMessage = loginRes.errorOrNull;
      });
      return;
    }

    final Result<List<RecordingSegment>> queryRes =
        await client.queryRecordings(
          channel: _selectedChannel,
          date: _selectedDate,
        );
    await client.close();

    if (!mounted) {
      return;
    }

    if (queryRes is Success<List<RecordingSegment>>) {
      final List<RecordingSegment> list = queryRes.value;
      setState(() {
        _segments = list;
        _isLoadingFiles = false;
      });
      if (list.isNotEmpty && _activeSegment == null) {
        _playSegment(list.last);
      }
    } else if (queryRes is Failure<List<RecordingSegment>>) {
      setState(() {
        _isLoadingFiles = false;
        _errorMessage = queryRes.message;
      });
    }
  }

  Future<void> _playSegment(
    RecordingSegment segment, {
    DateTime? startFromTime,
  }) async {
    _seekDebounceTimer?.cancel();
    final int myPlayGen = ++_playGeneration;

    final DateTime effectiveStart = startFromTime != null &&
            startFromTime.isAfter(segment.beginTime) &&
            startFromTime.isBefore(segment.endTime)
        ? startFromTime
        : segment.beginTime;

    setState(() {
      _activeSegment = segment;
      _streamStartTime = effectiveStart;
      _currentEventTime = effectiveStart;
      _needleTime = effectiveStart;
      _isSeekPending = false;
      _hasNewStreamResetPos = false;
      _isStartingStream = true;
      _errorMessage = null;
    });
    _eventTimeNotifier.value = effectiveStart;
    _needleTimeNotifier.value = effectiveStart;
    _proxyServer.isAudioEnabled = !_isMuted;
    unawaited(_player.pause());

    final Result<String> proxyRes = await _proxyServer.startSegmentProxy(
      device: widget.device,
      segment: segment,
      startFromTime:
          effectiveStart != segment.beginTime ? effectiveStart : null,
      timeout: Duration(seconds: _settings.dvripTimeoutSeconds.clamp(2, 30)),
      keepAliveInterval:
          Duration(seconds: _settings.keepAliveSeconds.clamp(5, 120)),
    );

    if (!mounted || myPlayGen != _playGeneration) {
      return;
    }

    if (proxyRes is Success<String>) {
      await _player.open(Media(proxyRes.value), play: true);
      await _player.setVolume(_isMuted ? 0.0 : 100.0);
      if (_playbackSpeed != 1.0) {
        await _player.setRate(_playbackSpeed);
      }
      if (mounted && myPlayGen == _playGeneration) {
        setState(() => _isStartingStream = false);
      }
    } else if (proxyRes is Failure<String>) {
      if (proxyRes.message == PlaybackProxyServer.supersededErrorCode) {
        return;
      }
      setState(() {
        _isStartingStream = false;
        _errorMessage = proxyRes.message;
      });
    }
  }

  RecordingSegment? _segmentAtTime(DateTime time) {
    return PlaybackTimelineLogic.resolveBestSegmentAtTime(
      time,
      _segments,
      filterTypeIndex: _filterTypeIndex,
    );
  }

  /// Agenda uma busca com precisão de segundo e debounce de rede, mantendo a agulha
  /// exatamente onde o usuário posicionou sem ser puxada pelo stream anterior.
  void _schedulePrecisionSeek(
    DateTime rawTarget, {
    Duration debounce = const Duration(milliseconds: 380),
  }) {
    if (_segments.isEmpty) {
      return;
    }
    final DateTime target = PlaybackTimelineLogic.clampToSelectedDate(
      rawTarget,
      _selectedDate,
    );
    _seekDebounceTimer?.cancel();
    unawaited(_player.pause());

    setState(() {
      _needleTime = target;
      _currentEventTime = target;
      _isSeekPending = true;
      _hasNewStreamResetPos = false;
      _errorMessage = null;
    });
    _needleTimeNotifier.value = target;
    _eventTimeNotifier.value = target;

    _seekDebounceTimer = Timer(debounce, () {
      if (mounted) {
        _executeSeekToTime(target);
      }
    });
  }

  void _executeSeekToTime(DateTime target) {
    if (_segments.isEmpty) {
      setState(() => _isSeekPending = false);
      return;
    }

    // 1. Procura o melhor segmento que contém target (priorizando Movimento/Alarme sobre Contínuo)
    final RecordingSegment? match = _segmentAtTime(target);
    if (match != null) {
      _playSegment(match, startFromTime: target);
      return;
    }

    // 2. Target está em um intervalo sem gravação: busca o segmento mais próximo
    final RecordingSegment? nearestSeg =
        PlaybackTimelineLogic.resolveNearestSegment(
          target,
          _segments,
          filterTypeIndex: _filterTypeIndex,
        );

    if (nearestSeg != null) {
      final DateFormat tf = DateFormat('HH:mm:ss');
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'Sem gravação às ${tf.format(target)}. Saltando para evento às ${tf.format(nearestSeg.beginTime)}.',
          ),
        ),
      );
      _playSegment(nearestSeg);
    } else {
      setState(() => _isSeekPending = false);
    }
  }

  void _playNextSegment() {
    if (_segments.isEmpty || _activeSegment == null) {
      return;
    }
    final int idx = _segments.indexOf(_activeSegment!);
    if (idx >= 0 && idx < _segments.length - 1) {
      _playSegment(_segments[idx + 1]);
    }
  }

  void _playPreviousSegment() {
    if (_segments.isEmpty || _activeSegment == null) {
      return;
    }
    final int idx = _segments.indexOf(_activeSegment!);
    if (idx > 0) {
      _playSegment(_segments[idx - 1]);
    }
  }

  void _jumpOffset(Duration delta) {
    HapticFeedback.selectionClick();
    final DateTime baseTime = _isSeekPending ? _needleTime : _currentEventTime;
    final DateTime target = baseTime.add(delta);
    _schedulePrecisionSeek(
      target,
      debounce: const Duration(milliseconds: 420),
    );
  }

  Future<void> _togglePlayPause() async {
    await _player.playOrPause();
  }

  Future<void> _toggleMute() async {
    final bool nextMuted = !_isMuted;
    _proxyServer.isAudioEnabled = !nextMuted;
    if (nextMuted) {
      await NativeAudioService.instance.stopPlayback();
    }
    await _player.setVolume(nextMuted ? 0.0 : 100.0);
    if (mounted) {
      setState(() => _isMuted = nextMuted);
    }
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
      _showFullscreenHud = true;
    });
  }

  Future<void> _capturePlaybackSnapshot() async {
    try {
      final Uint8List? pngBytes = await _player.screenshot();
      if (pngBytes == null || pngBytes.isEmpty) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Aguarde o quadro de vídeo carregar para capturar.'),
          ),
        );
        return;
      }

      File? savedFile;
      if (widget.repository is LocalDeviceRepository) {
        final LocalDeviceRepository localRepo =
            widget.repository as LocalDeviceRepository;
        final Result<File> saved = await localRepo.saveSnapshotBytes(
          deviceName: '${widget.device.name}_REC',
          channelNumber: _selectedChannel + 1,
          pngBytes: pngBytes,
        );
        if (saved is Success<File>) {
          savedFile = saved.value;
        }
      } else {
        final Directory baseDir = await getApplicationDocumentsDirectory();
        final Directory snapDir = Directory(
          '${baseDir.path}${Platform.pathSeparator}XMEyeLocalSnapshots',
        );
        if (!await snapDir.exists()) {
          await snapDir.create(recursive: true);
        }
        final String id = 'pb_${DateTime.now().millisecondsSinceEpoch}';
        final File file = File(
          '${snapDir.path}${Platform.pathSeparator}$id.png',
        );
        await file.writeAsBytes(pngBytes, flush: true);
        savedFile = file;
      }

      widget.onSnapshotsChanged?.call();

      if (!mounted || savedFile == null) {
        return;
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Foto da gravação salva no Álbum: ${savedFile.path}',
          ),
          backgroundColor: XmeyeColors.primary,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Falha ao capturar imagem: $e')),
      );
    }
  }

  Future<void> _cycleSpeed() async {
    final List<double> speeds = <double>[0.5, 1.0, 2.0, 4.0, 8.0];
    final int nextIdx = (speeds.indexOf(_playbackSpeed) + 1) % speeds.length;
    final double newSpeed = speeds[nextIdx];
    await _player.setRate(newSpeed);
    setState(() => _playbackSpeed = newSpeed);
  }

  void _setZoomPreset(TimelineZoomLevel level) {
    setState(() {
      _zoomLevel = level;
      _visibleDurationSeconds = level.duration.inSeconds.toDouble();
    });
  }

  void _zoomIn() {
    final double next = (_visibleDurationSeconds * 0.65).clamp(
      _minZoomSeconds,
      _maxZoomSeconds,
    );
    setState(() {
      _visibleDurationSeconds = next;
      _zoomLevel = _closestZoomPreset(next);
    });
  }

  void _zoomOut() {
    final double next = (_visibleDurationSeconds * 1.5).clamp(
      _minZoomSeconds,
      _maxZoomSeconds,
    );
    setState(() {
      _visibleDurationSeconds = next;
      _zoomLevel = _closestZoomPreset(next);
    });
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
        _activeSegment = null;
      });
      _queryFilesForDate();
    }
  }

  void _shiftDay(int deltaDays) {
    setState(() {
      _selectedDate = _selectedDate.add(Duration(days: deltaDays));
      _activeSegment = null;
    });
    _queryFilesForDate();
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

    final List<ChannelEntity> channels = widget.device.effectiveChannels;
    final ChannelEntity currentChannel = channels.firstWhere(
      (ChannelEntity c) => c.index == _selectedChannel,
      orElse: () => ChannelEntity(
        index: _selectedChannel,
        name: 'Canal ${_selectedChannel + 1}',
      ),
    );

    final DateFormat dateFormatter = DateFormat('yyyy-MM-dd');
    final DateFormat timeFormatter = DateFormat('HH:mm:ss');

    // Filtra lista de segmentos de acordo com aba selecionada
    final List<RecordingSegment> filteredSegments = _segments.where((seg) {
      if (_filterTypeIndex == 1) {
        return seg.isMotion;
      }
      if (_filterTypeIndex == 2) {
        return seg.isRegular;
      }
      if (_filterTypeIndex == 3) {
        return seg.isAlarm;
      }
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: isImmersive ? Colors.black : XmeyeColors.background,
      appBar: isImmersive
          ? null
          : AppBar(
              title: Text(
                'Reprodução — ${widget.device.name}',
                overflow: TextOverflow.ellipsis,
              ),
              actions: <Widget>[
                IconButton(
                  tooltip: 'Tela Cheia',
                  icon: const Icon(Icons.fullscreen_rounded),
                  onPressed: _toggleFullscreenMode,
                ),
              ],
            ),
      body: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          if (isImmersive) {
            return _buildImmersivePlaybackView(
              currentChannel: currentChannel,
              dateFormatter: dateFormatter,
              timeFormatter: timeFormatter,
            );
          }

          final bool isLandscape =
              constraints.maxWidth > constraints.maxHeight;
          final double videoHeight = isLandscape
              ? (constraints.maxHeight * 0.42).clamp(160.0, 360.0)
              : (constraints.maxWidth * 9.0 / 16.0).clamp(
                  160.0,
                  constraints.maxHeight * 0.42,
                );

          return Column(
            children: <Widget>[
              // 1. Player de vídeo 16:9 inviolável com BoxFit.contain e OSD
              SizedBox(
                height: videoHeight,
                width: double.infinity,
                child: Container(
                  color: Colors.black,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: _buildVideoViewportStack(
                        currentChannel: currentChannel,
                        dateFormatter: dateFormatter,
                        timeFormatter: timeFormatter,
                        showBottomTransport: true,
                      ),
                    ),
                  ),
                ),
              ),

              // 2. Barra de Data e Seleção de Canal Responsiva (sem overflow em telas estreitas)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: 'Dia Anterior',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => _shiftDay(-1),
                    ),
                    InkWell(
                      onTap: _pickDate,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.black26),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(
                              Icons.calendar_today,
                              size: 14,
                              color: XmeyeColors.primary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              dateFormatter.format(_selectedDate),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: 'Próximo Dia',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => _shiftDay(1),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                            isExpanded: true,
                            isDense: true,
                            value: _selectedChannel,
                            items: channels.map((ChannelEntity ch) {
                              return DropdownMenuItem<int>(
                                value: ch.index,
                                child: Text(
                                  '${ch.codeLabel}: ${ch.name}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              );
                            }).toList(),
                            onChanged: (int? val) {
                              if (val != null && val != _selectedChannel) {
                                setState(() {
                                  _selectedChannel = val;
                                  _activeSegment = null;
                                });
                                _queryFilesForDate();
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: 'Recarregar Gravações',
                      icon: const Icon(
                        Icons.refresh,
                        color: XmeyeColors.primary,
                        size: 20,
                      ),
                      onPressed: _queryFilesForDate,
                    ),
                  ],
                ),
              ),

              // 3. Barra Superior da Linha do Tempo + Régua Interativa com Modo Pinça (2 dedos)
              _buildTimelineSection(timeFormatter: timeFormatter),

              if (_isLoadingFiles) const LinearProgressIndicator(minHeight: 2),

              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(
                      color: XmeyeColors.recordRed,
                      fontSize: 12,
                    ),
                  ),
                ),

              // 4. Abas de Filtro de Eventos (Rolagem horizontal limpa em mobile)
              Container(
                width: double.infinity,
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('Todos (${_segments.length})'),
                        selected: _filterTypeIndex == 0,
                        onSelected: (bool sel) {
                          if (sel) {
                            setState(() => _filterTypeIndex = 0);
                          }
                        },
                      ),
                      const SizedBox(width: 6),
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(
                          Icons.motion_photos_on_rounded,
                          size: 15,
                          color: Color(0xFFFF9800),
                        ),
                        label: Text(
                          'Movimento (${_segments.where((s) => s.isMotion).length})',
                        ),
                        selected: _filterTypeIndex == 1,
                        onSelected: (bool sel) {
                          if (sel) {
                            setState(() => _filterTypeIndex = 1);
                          }
                        },
                      ),
                      const SizedBox(width: 6),
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(
                          Icons.videocam_rounded,
                          size: 15,
                          color: Color(0xFF2196F3),
                        ),
                        label: Text(
                          'Contínuo (${_segments.where((s) => s.isRegular).length})',
                        ),
                        selected: _filterTypeIndex == 2,
                        onSelected: (bool sel) {
                          if (sel) {
                            setState(() => _filterTypeIndex = 2);
                          }
                        },
                      ),
                      if (_segments.any((s) => s.isAlarm)) ...<Widget>[
                        const SizedBox(width: 6),
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(
                            Icons.warning_rounded,
                            size: 15,
                            color: XmeyeColors.recordAlarm,
                          ),
                          label: Text(
                            'Alarme (${_segments.where((s) => s.isAlarm).length})',
                          ),
                          selected: _filterTypeIndex == 3,
                          onSelected: (bool sel) {
                            if (sel) {
                              setState(() => _filterTypeIndex = 3);
                            }
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // 5. Lista de arquivos de gravação retornados por OPFileQuery
              Expanded(
                child: filteredSegments.isEmpty && !_isLoadingFiles
                    ? const Center(
                        child: Text(
                          'Nenhuma gravação encontrada com este filtro.',
                          style: TextStyle(color: XmeyeColors.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: filteredSegments.length,
                        itemBuilder: (BuildContext context, int index) {
                          final RecordingSegment seg = filteredSegments[
                              filteredSegments.length - 1 - index];
                          final bool isSelected =
                              _activeSegment?.fileName == seg.fileName;

                          Color badgeColor = XmeyeColors.recordRegular;
                          IconData eventIcon = Icons.videocam_rounded;
                          if (seg.isMotion) {
                            badgeColor = XmeyeColors.recordMotion;
                            eventIcon = Icons.motion_photos_on_rounded;
                          } else if (seg.isAlarm) {
                            badgeColor = XmeyeColors.recordAlarm;
                            eventIcon = Icons.warning_rounded;
                          }

                          return Card(
                            margin: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            color: isSelected
                                ? XmeyeColors.primary.withValues(alpha: 0.12)
                                : Colors.white,
                            child: ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 2,
                              ),
                              leading: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: badgeColor.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  eventIcon,
                                  color: badgeColor,
                                  size: 20,
                                ),
                              ),
                              title: Wrap(
                                spacing: 6,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: <Widget>[
                                  Text(
                                    '${timeFormatter.format(seg.beginTime)} → ${timeFormatter.format(seg.endTime)}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isSelected
                                          ? FontWeight.bold
                                          : FontWeight.w600,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      seg.type.label,
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.bold,
                                        color: badgeColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              subtitle: Text(
                                '${seg.duration.inMinutes}m ${seg.duration.inSeconds % 60}s • ${seg.sizeMegabytes.toStringAsFixed(1)} MB',
                                style: const TextStyle(fontSize: 11),
                              ),
                              trailing: FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  backgroundColor: isSelected
                                      ? XmeyeColors.primary
                                      : XmeyeColors.background,
                                  foregroundColor: isSelected
                                      ? Colors.white
                                      : XmeyeColors.textPrimary,
                                ),
                                onPressed: () => _playSegment(seg),
                                child: Text(
                                  isSelected ? 'Tocando' : 'Abrir',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              ),
                              onTap: () => _playSegment(seg),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildVideoViewportStack({
    required ChannelEntity currentChannel,
    required DateFormat dateFormatter,
    required DateFormat timeFormatter,
    required bool showBottomTransport,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Container(
          color: Colors.black,
          child: RepaintBoundary(
            child: SurveillanceZoomViewer(
              key: ValueKey<String>(
                'playback_zoom_${currentChannel.index}',
              ),
              badgeAlignment: Alignment.bottomCenter,
              child: Video(
                controller: _videoController,
                controls: NoVideoControls,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
        if (_isStartingStream)
          const Center(
            child: CircularProgressIndicator(
              color: XmeyeColors.primary,
            ),
          ),

        // Top Bar OSD: Horário real do evento (Wall-clock Time) sem overflow em mobile
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 5,
              ),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.black87,
                    Colors.transparent,
                  ],
                ),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: XmeyeColors.recordRed,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '${currentChannel.codeLabel}: ${currentChannel.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: Colors.white24,
                        width: 0.8,
                      ),
                    ),
                    child: ValueListenableBuilder<DateTime>(
                      valueListenable: _eventTimeNotifier,
                      builder: (
                        BuildContext context,
                        DateTime eventTime,
                        _,
                      ) {
                        return Text(
                          '${dateFormatter.format(eventTime)} ${timeFormatter.format(eventTime)}',
                          style: const TextStyle(
                            color: Color(0xFF6FD26B),
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                          ),
                        );
                      },
                    ),
                  ),
                  if (_activeSegment != null) ...<Widget>[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _activeSegment!.isMotion
                            ? XmeyeColors.recordMotion
                            : (_activeSegment!.isAlarm
                                ? XmeyeColors.recordAlarm
                                : XmeyeColors.recordRegular),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        _activeSegment!.type.label.toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),

        // Bottom CCTV Controls Bar (compacto e responsivo em mobile)
        if (showBottomTransport)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildTransportControlsBar(timeFormatter: timeFormatter),
          ),
      ],
    );
  }

  Widget _buildTransportControlsBar({required DateFormat timeFormatter}) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 6,
        vertical: 2,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: <Color>[
            Colors.black87,
            Colors.transparent,
          ],
        ),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            tooltip: _isPlaying ? 'Pausar' : 'Reproduzir',
            icon: Icon(
              _isPlaying
                  ? Icons.pause_circle_outline_rounded
                  : Icons.play_circle_outline_rounded,
              color: Colors.white,
              size: 26,
            ),
            onPressed: _togglePlayPause,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
            tooltip: 'Evento Anterior',
            icon: const Icon(
              Icons.skip_previous_rounded,
              color: Colors.white,
              size: 20,
            ),
            onPressed: _playPreviousSegment,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
            tooltip: 'Voltar 10 segundos',
            icon: const Icon(
              Icons.replay_10_rounded,
              color: Colors.white,
              size: 19,
            ),
            onPressed: () => _jumpOffset(const Duration(seconds: -10)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
            tooltip: 'Avançar 10 segundos',
            icon: const Icon(
              Icons.forward_10_rounded,
              color: Colors.white,
              size: 19,
            ),
            onPressed: () => _jumpOffset(const Duration(seconds: 10)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
            tooltip: 'Próximo Evento',
            icon: const Icon(
              Icons.skip_next_rounded,
              color: Colors.white,
              size: 20,
            ),
            onPressed: _playNextSegment,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: ValueListenableBuilder<DateTime>(
              valueListenable: _eventTimeNotifier,
              builder: (
                BuildContext context,
                DateTime eventTime,
                _,
              ) {
                final String endSuffix = _activeSegment != null
                    ? ' / ${timeFormatter.format(_activeSegment!.endTime)}'
                    : '';
                return Text(
                  '${timeFormatter.format(eventTime)}$endSuffix',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                );
              },
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
            tooltip: _isMuted
                ? 'Ativar Áudio da Gravação'
                : 'Silenciar Áudio',
            icon: Icon(
              _isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              color: _isMuted ? Colors.white60 : XmeyeColors.primary,
              size: 20,
            ),
            onPressed: _toggleMute,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
            tooltip: 'Capturar Foto da Gravação',
            icon: const Icon(
              Icons.camera_alt_outlined,
              color: Colors.white,
              size: 19,
            ),
            onPressed: _capturePlaybackSnapshot,
          ),
          const SizedBox(width: 2),
          InkWell(
            onTap: _cycleSpeed,
            borderRadius: BorderRadius.circular(4),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 5,
                vertical: 2,
              ),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '${_playbackSpeed}x',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
            tooltip: _isFullscreen ? 'Sair de Tela Cheia' : 'Tela Cheia',
            icon: Icon(
              _isFullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              color: Colors.white,
              size: 21,
            ),
            onPressed: _toggleFullscreenMode,
          ),
        ],
      ),
    );
  }

  /// Constrói a seção da Linha do Tempo com suporte nativo a:
  /// - Zoom em modo pinça com 2 dedos (`onScaleStart` / `onScaleUpdate` / `onScaleEnd`)
  /// - Arraste horizontal suave com 1 dedo (scrubbing com indicador flutuante)
  /// - Roda do mouse no desktop (`PointerScrollEvent`)
  /// - Botões rápidos de zoom (`24h`, `12h`, `4h`, `1h`, `30m`, `10m`)
  Widget _buildTimelineSection({required DateFormat timeFormatter}) {
    final Duration currentVisibleDuration = Duration(
      milliseconds: (_visibleDurationSeconds * 1000).round(),
    );

    return Container(
      color: const Color(0xFF14161C),
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // Barra de Legenda e Seletor de Zoom (Scroll horizontal seguro p/ telas pequenas)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  _buildLegendItem(
                    color: XmeyeColors.recordRegular,
                    label: 'Contínuo',
                  ),
                  const SizedBox(width: 8),
                  _buildLegendItem(
                    color: XmeyeColors.recordMotion,
                    label: 'Movimento',
                  ),
                  const SizedBox(width: 8),
                  _buildLegendItem(
                    color: XmeyeColors.recordAlarm,
                    label: 'Alarme',
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white10,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(
                          Icons.pinch_outlined,
                          color: Colors.white70,
                          size: 12,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Pinça: ${_formatZoomWindowLabel(_visibleDurationSeconds)}',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Diminuir Zoom (-)',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    icon: const Icon(
                      Icons.zoom_out,
                      color: Colors.white70,
                      size: 17,
                    ),
                    onPressed: _zoomOut,
                  ),
                  ...TimelineZoomLevel.values.map((TimelineZoomLevel lvl) {
                    final bool isCurrent = _zoomLevel == lvl &&
                        (lvl.duration.inSeconds - _visibleDurationSeconds)
                                .abs() <
                            120;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: InkWell(
                        onTap: () => _setZoomPreset(lvl),
                        borderRadius: BorderRadius.circular(4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: isCurrent
                                ? XmeyeColors.primary
                                : Colors.white12,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            lvl.label,
                            style: TextStyle(
                              color: isCurrent ? Colors.white : Colors.white70,
                              fontSize: 10,
                              fontWeight: isCurrent
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                  IconButton(
                    tooltip: 'Aumentar Zoom (+)',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    icon: const Icon(
                      Icons.zoom_in,
                      color: Colors.white70,
                      size: 17,
                    ),
                    onPressed: _zoomIn,
                  ),
                ],
              ),
            ),
          ),

          // Barra de Precisão de Horário (Ajuste Fino -1m/-10s/-1s/+1s/+10s/+1m + Seletor Direto HH:mm:ss)
          _buildPrecisionTimeBar(timeFormatter: timeFormatter),

          // Bolha Flutuante de Feedback Tátil durante Arraste (Scrub), Pinça (Zoom) ou Ajuste Fino
          if (_isScrubbing || _isPinchingTimeline || _isSeekPending)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: ValueListenableBuilder<DateTime>(
                valueListenable: _needleTimeNotifier,
                builder: (BuildContext context, DateTime needleTime, _) {
                  final RecordingSegment? hoverSeg = _segmentAtTime(needleTime);
                  final String segBadge = hoverSeg != null
                      ? ' • ${hoverSeg.type.label}'
                      : ' • Sem gravação';
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: _isPinchingTimeline
                          ? XmeyeColors.primary
                          : const Color(0xFF282C3A),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white24, width: 0.8),
                    ),
                    child: Text(
                      _isPinchingTimeline
                          ? '🔍 Zoom em Pinça: Janela de ${_formatZoomWindowLabel(_visibleDurationSeconds)} (${timeFormatter.format(needleTime)})'
                          : '🎯 Horário selecionado: ${timeFormatter.format(needleTime)}$segBadge',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  );
                },
              ),
            ),

          // Área Tátil da Linha do Tempo (Suporta Pinça de 2 dedos + Arraste de 1 dedo com estabilização + Clique direto)
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints timelineConstraints) {
              final double renderWidth = timelineConstraints.maxWidth > 0
                  ? timelineConstraints.maxWidth
                  : 400.0;

              return Listener(
                onPointerSignal: (PointerSignalEvent event) {
                  if (event is PointerScrollEvent) {
                    if (event.scrollDelta.dy < 0) {
                      _zoomIn();
                    } else {
                      _zoomOut();
                    }
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: (ScaleStartDetails details) {
                    _seekDebounceTimer?.cancel();
                    unawaited(_player.pause());
                    _scaleStartDurationSeconds = _visibleDurationSeconds;
                    _isPinchingTimeline = details.pointerCount >= 2;
                    _hadMultiTouchInGesture = _isPinchingTimeline;
                    _isScrubbing = true;
                    _gestureStartLocalX = details.localFocalPoint.dx;
                    _gestureTotalTravelPx = 0.0;
                    _gestureStartNeedleTime = _needleTime;
                    _gestureStopwatch
                      ..reset()
                      ..start();
                    _scrubHistory
                      ..clear()
                      ..add((elapsedMs: 0, time: _needleTime));
                    setState(() {});
                  },
                  onScaleUpdate: (ScaleUpdateDetails details) {
                    _gestureTotalTravelPx += details.focalPointDelta.distance;
                    if (details.pointerCount >= 2 ||
                        (details.scale - 1.0).abs() > 0.015) {
                      // Gesto de Pinça (2 dedos): ajusta a janela de tempo continuamente
                      final double nextSeconds =
                          (_scaleStartDurationSeconds / details.scale).clamp(
                            _minZoomSeconds,
                            _maxZoomSeconds,
                          );
                      setState(() {
                        _isPinchingTimeline = true;
                        _hadMultiTouchInGesture = true;
                        _visibleDurationSeconds = nextSeconds;
                        _zoomLevel = _closestZoomPreset(nextSeconds);
                      });
                    } else if (!_hadMultiTouchInGesture) {
                      // Arraste de 1 dedo: move a agulha com amortecimento adaptativo para precisão de segundos
                      final double dx = details.focalPointDelta.dx;
                      if (dx.abs() > 0.05) {
                        final int deltaMs =
                            PlaybackTimelineLogic.computeAdaptiveScrubDeltaMs(
                              dx: dx,
                              visibleDurationSeconds: _visibleDurationSeconds,
                              renderWidth: renderWidth,
                            );
                        final DateTime nextNeedle =
                            PlaybackTimelineLogic.clampToSelectedDate(
                              _needleTime.add(Duration(milliseconds: deltaMs)),
                              _selectedDate,
                            );
                        _needleTime = nextNeedle;
                        _currentEventTime = nextNeedle;
                        _needleTimeNotifier.value = nextNeedle;
                        _eventTimeNotifier.value = nextNeedle;

                        final int elapsed =
                            _gestureStopwatch.elapsedMilliseconds;
                        _scrubHistory.add((
                          elapsedMs: elapsed,
                          time: nextNeedle,
                        ));
                        _scrubHistory.removeWhere(
                          (s) => elapsed - s.elapsedMs > 320,
                        );
                      }
                    }
                  },
                  onScaleEnd: (ScaleEndDetails details) {
                    _gestureStopwatch.stop();
                    final bool wasSingleFinger = !_hadMultiTouchInGesture;
                    final int elapsedMs = _gestureStopwatch.elapsedMilliseconds;
                    final double totalTravel = _gestureTotalTravelPx;

                    setState(() {
                      _isScrubbing = false;
                      _isPinchingTimeline = false;
                      _hadMultiTouchInGesture = false;
                    });

                    if (!wasSingleFinger) {
                      return;
                    }

                    // Se foi um toque rápido (tap < 260ms e deslocamento < 9px), salta para o ponto clicado na régua
                    if (elapsedMs < 260 && totalTravel < 9.0) {
                      final double centerX = renderWidth / 2.0;
                      final double deltaX = _gestureStartLocalX - centerX;
                      final double msPerPixel =
                          (_visibleDurationSeconds * 1000.0) / renderWidth;
                      final int deltaMs = (deltaX * msPerPixel).round();
                      final DateTime tapTarget =
                          PlaybackTimelineLogic.clampToSelectedDate(
                            _gestureStartNeedleTime.add(
                              Duration(milliseconds: deltaMs),
                            ),
                            _selectedDate,
                          );
                      HapticFeedback.selectionClick();
                      _schedulePrecisionSeek(
                        tapTarget,
                        debounce: const Duration(milliseconds: 260),
                      );
                      return;
                    }

                    // Se foi arraste de 1 dedo, estabiliza os últimos ~85ms para que o ato de tirar
                    // o dedo do vidro não puxe o ponteiro para fora do horário escolhido
                    final DateTime stabilizedTarget =
                        PlaybackTimelineLogic.stabilizeReleaseTime(
                          currentNeedle: _needleTime,
                          recentSamples: _scrubHistory,
                          releaseElapsedMs: elapsedMs,
                        );
                    _schedulePrecisionSeek(
                      stabilizedTarget,
                      debounce: const Duration(milliseconds: 300),
                    );
                  },
                  onTapUp: (TapUpDetails details) {
                    final double centerX = renderWidth / 2.0;
                    final double deltaX = details.localPosition.dx - centerX;
                    final double msPerPixel =
                        (_visibleDurationSeconds * 1000.0) / renderWidth;
                    final int deltaMs = (deltaX * msPerPixel).round();
                    final DateTime target =
                        PlaybackTimelineLogic.clampToSelectedDate(
                          _needleTime.add(Duration(milliseconds: deltaMs)),
                          _selectedDate,
                        );
                    HapticFeedback.selectionClick();
                    _schedulePrecisionSeek(
                      target,
                      debounce: const Duration(milliseconds: 260),
                    );
                  },
                  child: RepaintBoundary(
                    child: SizedBox(
                      height: 60,
                      width: double.infinity,
                      child: ValueListenableBuilder<DateTime>(
                        valueListenable: _needleTimeNotifier,
                        builder: (
                          BuildContext context,
                          DateTime needleTime,
                          _,
                        ) {
                          return CustomPaint(
                            size: Size(renderWidth, 60),
                            painter: _ZoomableTimelinePainter(
                              centerTime: needleTime,
                              visibleDuration: currentVisibleDuration,
                              segments: _segments,
                              activeSegment: _activeSegment,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// Barra dedicada de Ajuste Fino (`-1m`, `-10s`, `-1s`, `+1s`, `+10s`, `+1m`) e seletor
  /// direto de horário (`HH:mm:ss`), permitindo cravar qualquer segundo sem esforço em telas móveis.
  Widget _buildPrecisionTimeBar({required DateFormat timeFormatter}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          _buildFineStepButton(
            label: '-1m',
            delta: const Duration(minutes: -1),
          ),
          const SizedBox(width: 4),
          _buildFineStepButton(
            label: '-10s',
            delta: const Duration(seconds: -10),
          ),
          const SizedBox(width: 4),
          _buildFineStepButton(
            label: '-1s',
            delta: const Duration(seconds: -1),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: ValueListenableBuilder<DateTime>(
              valueListenable: _needleTimeNotifier,
              builder: (BuildContext context, DateTime needleTime, _) {
                final RecordingSegment? seg = _segmentAtTime(needleTime);
                Color dotColor = Colors.white38;
                if (seg != null) {
                  dotColor = seg.isAlarm
                      ? XmeyeColors.recordAlarm
                      : (seg.isMotion
                          ? XmeyeColors.recordMotion
                          : XmeyeColors.recordRegular);
                }
                return InkWell(
                  onTap: _showExactTimePickerDialog,
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF222634),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _isSeekPending
                            ? XmeyeColors.primary
                            : Colors.white24,
                        width: 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            timeFormatter.format(needleTime),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFF6FD26B),
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.edit_calendar_rounded,
                          color: Colors.white70,
                          size: 13,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 6),
          _buildFineStepButton(
            label: '+1s',
            delta: const Duration(seconds: 1),
          ),
          const SizedBox(width: 4),
          _buildFineStepButton(
            label: '+10s',
            delta: const Duration(seconds: 10),
          ),
          const SizedBox(width: 4),
          _buildFineStepButton(
            label: '+1m',
            delta: const Duration(minutes: 1),
          ),
        ],
      ),
    );
  }

  Widget _buildFineStepButton({
    required String label,
    required Duration delta,
  }) {
    return Material(
      color: Colors.white10,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: () => _jumpOffset(delta),
        borderRadius: BorderRadius.circular(5),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4.5),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ),
    );
  }

  /// Abre um seletor direto de `Hora : Minuto : Segundo` (`HH:mm:ss`) para permitir
  /// ir diretamente ao segundo exato desejado sem precisar arrastar a régua.
  Future<void> _showExactTimePickerDialog() async {
    int selectedHour = _needleTime.hour;
    int selectedMinute = _needleTime.minute;
    int selectedSecond = _needleTime.second;

    final DateTime? picked = await showDialog<DateTime>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            Widget buildSpinnerColumn({
              required String title,
              required int value,
              required int max,
              required ValueChanged<int> onChanged,
            }) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 11,
                      color: XmeyeColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                    onPressed: () =>
                        setDialogState(() => onChanged((value + 1) % (max + 1))),
                  ),
                  Container(
                    width: 54,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: XmeyeColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: XmeyeColors.primary.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      value.toString().padLeft(2, '0'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                    onPressed: () => setDialogState(
                      () => onChanged((value - 1 + (max + 1)) % (max + 1)),
                    ),
                  ),
                ],
              );
            }

            return AlertDialog(
              title: const Text(
                'Ir para Horário Exato',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text(
                    'Ajuste a hora, minuto e segundo exatos da gravação:',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: XmeyeColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      buildSpinnerColumn(
                        title: 'Hora',
                        value: selectedHour,
                        max: 23,
                        onChanged: (int v) => selectedHour = v,
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          ':',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      buildSpinnerColumn(
                        title: 'Minuto',
                        value: selectedMinute,
                        max: 59,
                        onChanged: (int v) => selectedMinute = v,
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          ':',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      buildSpinnerColumn(
                        title: 'Segundo',
                        value: selectedSecond,
                        max: 59,
                        onChanged: (int v) => selectedSecond = v,
                      ),
                    ],
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancelar'),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Ir para Horário'),
                  onPressed: () {
                    Navigator.of(dialogContext).pop(
                      DateTime(
                        _selectedDate.year,
                        _selectedDate.month,
                        _selectedDate.day,
                        selectedHour,
                        selectedMinute,
                        selectedSecond,
                      ),
                    );
                  },
                ),
              ],
            );
          },
        );
      },
    );

    if (picked != null && mounted) {
      _schedulePrecisionSeek(
        picked,
        debounce: const Duration(milliseconds: 120),
      );
    }
  }

  /// Visualização Imersiva em Tela Cheia / Paisagem Mobile com linha do tempo interativa sobreposta.
  Widget _buildImmersivePlaybackView({
    required ChannelEntity currentChannel,
    required DateFormat dateFormatter,
    required DateFormat timeFormatter,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => setState(() => _showFullscreenHud = !_showFullscreenHud),
      child: Container(
        color: Colors.black,
        width: double.infinity,
        height: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // Vídeo 16:9 estrito centralizado
            Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _buildVideoViewportStack(
                  currentChannel: currentChannel,
                  dateFormatter: dateFormatter,
                  timeFormatter: timeFormatter,
                  showBottomTransport: false,
                ),
              ),
            ),

            if (_showFullscreenHud) ...<Widget>[
              // Botão superior esquerdo para sair da tela cheia
              Positioned(
                top: MediaQuery.of(context).padding.top + 10,
                left: MediaQuery.of(context).padding.left + 12,
                child: Material(
                  color: Colors.black54,
                  shape: const CircleBorder(
                    side: BorderSide(color: Colors.white30),
                  ),
                  child: IconButton(
                    tooltip: 'Voltar ao Modo Normal',
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    onPressed: _toggleFullscreenMode,
                  ),
                ),
              ),

              // Rodapé com controles de transporte + Linha do tempo com zoom em pinça
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black.withValues(alpha: 0.78),
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).padding.bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildTransportControlsBar(timeFormatter: timeFormatter),
                      _buildTimelineSection(timeFormatter: timeFormatter),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLegendItem({required Color color, required String label}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 10.5),
        ),
      ],
    );
  }
}

/// CustomPainter da régua interativa de reprodução remota.
/// Suporta zoom contínuo em modo pinça (`visibleDuration`), agulha centralizada (needle),
/// blocos de gravação coloridos (Movimento, Alarme, Contínuo) e graduação adaptativa sem sobreposição.
class _ZoomableTimelinePainter extends CustomPainter {
  static final DateFormat _tickHmFormat = DateFormat('HH:mm');
  static final DateFormat _tickHmsFormat = DateFormat('HH:mm:ss');

  final DateTime centerTime;
  final Duration visibleDuration;
  final List<RecordingSegment> segments;
  final RecordingSegment? activeSegment;

  const _ZoomableTimelinePainter({
    required this.centerTime,
    required this.visibleDuration,
    required this.segments,
    required this.activeSegment,
  });

  /// Calcula dinamicamente os passos (maior e menor) em segundos para que os rótulos de hora
  /// nunca se sobreponham, independentemente da largura da tela ou do nível de pinça.
  static (int majorSec, int minorSec) _computeAdaptiveSteps(
    int totalVisibleSeconds,
    double widthPx,
  ) {
    const List<(int, int)> candidates = <(int, int)>[
      (30, 5), // 30s major, 5s minor
      (60, 10), // 1m major, 10s minor
      (120, 30), // 2m major, 30s minor
      (300, 60), // 5m major, 1m minor
      (600, 120), // 10m major, 2m minor
      (900, 300), // 15m major, 5m minor
      (1800, 300), // 30m major, 5m minor
      (3600, 900), // 1h major, 15m minor
      (7200, 1800), // 2h major, 30m minor
      (14400, 3600), // 4h major, 1h minor
      (21600, 3600), // 6h major, 1h minor
    ];

    final double safeWidth = math.max(widthPx, 240.0);
    final int maxMajorTicks = math.max(2, (safeWidth / 68.0).floor());
    final double minMajorSec = totalVisibleSeconds / maxMajorTicks;

    for (final (int major, int minor) in candidates) {
      if (major >= minMajorSec) {
        return (major, minor);
      }
    }
    return candidates.last;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final double centerX = size.width / 2.0;
    final double totalMs =
        math.max(1000.0, visibleDuration.inMilliseconds.toDouble());
    final double pixelsPerMs = size.width / totalMs;

    // Fundo da régua
    final Paint bgPaint = Paint()
      ..color = const Color(0xFF1E212B)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(4),
      ),
      bgPaint,
    );

    final Paint segPaint = Paint()..style = PaintingStyle.fill;
    final Paint activeOutline = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    // 1. Desenha os blocos de gravação coloridos (RecordInfo) ordenados por camada
    // (Contínuo ao fundo, Movimento e Alarme em destaque no topo)
    final List<RecordingSegment> orderedSegments =
        PlaybackTimelineLogic.sortSegmentsForTimelinePaint(segments);
    for (final RecordingSegment seg in orderedSegments) {
      final double x1 = centerX +
          (seg.beginTime.difference(centerTime).inMilliseconds * pixelsPerMs);
      final double x2 = centerX +
          (seg.endTime.difference(centerTime).inMilliseconds * pixelsPerMs);

      if (x2 < 0 || x1 > size.width) {
        continue;
      }

      final double drawX1 = x1.clamp(0.0, size.width);
      final double drawX2 = math.max(x2, x1 + 2.5).clamp(0.0, size.width);

      Color color = XmeyeColors.recordRegular;
      if (seg.isMotion) {
        color = XmeyeColors.recordMotion;
      } else if (seg.isAlarm) {
        color = XmeyeColors.recordAlarm;
      } else if (seg.type == RecordingType.manual) {
        color = XmeyeColors.recordManual;
      }

      segPaint.color = color;

      // Barra de gravação na metade inferior da régua
      const double barTop = 20.0;
      final double barHeight = size.height - barTop - 4.0;
      final RRect segRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(drawX1, barTop, drawX2 - drawX1, barHeight),
        const Radius.circular(2),
      );
      canvas.drawRRect(segRRect, segPaint);

      // Destaque se for o segmento ativo
      if (activeSegment?.fileName == seg.fileName) {
        canvas.drawRRect(segRRect, activeOutline);
      }
    }

    // 2. Desenha graduações e rótulos de tempo adaptativos
    final DateTime visibleStart = centerTime.subtract(visibleDuration ~/ 2);
    final DateTime visibleEnd = centerTime.add(visibleDuration ~/ 2);

    final (int majorStepSec, int minorStepSec) = _computeAdaptiveSteps(
      visibleDuration.inSeconds,
      size.width,
    );

    final int startEpochSec = visibleStart.millisecondsSinceEpoch ~/ 1000;
    final int alignedStartSec =
        (startEpochSec ~/ minorStepSec) * minorStepSec;

    final Paint minorTickPaint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1.0;
    final Paint majorTickPaint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 1.5;

    final DateFormat tickFormat =
        majorStepSec < 60 ? _tickHmsFormat : _tickHmFormat;

    for (int sec = alignedStartSec;
        sec <= (visibleEnd.millisecondsSinceEpoch ~/ 1000) + minorStepSec;
        sec += minorStepSec) {
      final DateTime tickTime =
          DateTime.fromMillisecondsSinceEpoch(sec * 1000);
      final double x = centerX +
          (tickTime.difference(centerTime).inMilliseconds * pixelsPerMs);

      if (x < -15 || x > size.width + 15) {
        continue;
      }

      final bool isMajor = (sec % majorStepSec) == 0;
      if (isMajor) {
        canvas.drawLine(Offset(x, 0), Offset(x, 15), majorTickPaint);

        final String label = tickFormat.format(tickTime);
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 9.5,
              fontFamily: 'monospace',
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2.0, 3));
      } else {
        canvas.drawLine(Offset(x, 0), Offset(x, 8), minorTickPaint);
      }
    }

    // 3. Agulha Centralizadora Vermelha (Cursor Needle indicador de reprodução)
    final Paint needlePaint = Paint()
      ..color = const Color(0xFFFE5353)
      ..strokeWidth = 2.0;
    canvas.drawLine(
      Offset(centerX, 0),
      Offset(centerX, size.height),
      needlePaint,
    );

    // Triângulos superior e inferior (seta de centro estilo XMeye arrows)
    final Path topArrow = Path()
      ..moveTo(centerX - 5, 0)
      ..lineTo(centerX + 5, 0)
      ..lineTo(centerX, 6)
      ..close();
    final Path bottomArrow = Path()
      ..moveTo(centerX - 5, size.height)
      ..lineTo(centerX + 5, size.height)
      ..lineTo(centerX, size.height - 6)
      ..close();
    final Paint arrowPaint = Paint()
      ..color = const Color(0xFFFE5353)
      ..style = PaintingStyle.fill;
    canvas.drawPath(topArrow, arrowPaint);
    canvas.drawPath(bottomArrow, arrowPaint);
  }

  @override
  bool shouldRepaint(covariant _ZoomableTimelinePainter oldDelegate) {
    return oldDelegate.centerTime != centerTime ||
        oldDelegate.visibleDuration != visibleDuration ||
        oldDelegate.segments != segments ||
        oldDelegate.activeSegment != activeSegment;
  }
}
