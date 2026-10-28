import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../data/network/rtsp_url_builder.dart';
import '../../domain/entities/device_entity.dart';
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
/// linha do tempo com zoom dinâmico e destaque para Detecção de Movimento.
class PlaybackScreen extends StatefulWidget {
  final DeviceEntity device;
  final int initialChannelIndex;

  const PlaybackScreen({
    super.key,
    required this.device,
    this.initialChannelIndex = 0,
  });

  @override
  State<PlaybackScreen> createState() => _PlaybackScreenState();
}

class _PlaybackScreenState extends State<PlaybackScreen> {
  late final Player _player;
  late final VideoController _videoController;
  final PlaybackProxyServer _proxyServer = PlaybackProxyServer();

  late int _selectedChannel;
  DateTime _selectedDate = DateTime.now();
  List<RecordingSegment> _segments = const <RecordingSegment>[];
  RecordingSegment? _activeSegment;

  DateTime _streamStartTime = DateTime.now();
  DateTime _currentEventTime = DateTime.now();
  DateTime _needleTime = DateTime.now();

  TimelineZoomLevel _zoomLevel = TimelineZoomLevel.zoom1h;
  bool _isScrubbing = false;
  bool _isLoadingFiles = false;
  bool _isStartingStream = false;
  bool _isPlaying = true;
  double _playbackSpeed = 1.0;
  int _filterTypeIndex = 0; // 0 = Todos, 1 = Movimento, 2 = Contínuo
  String? _errorMessage;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<bool>? _playingSub;

  @override
  void initState() {
    super.initState();
    _selectedChannel = widget.initialChannelIndex.clamp(
      0,
      widget.device.channelCount - 1,
    );
    _player = Player();
    _videoController = VideoController(_player);

    _positionSub = _player.stream.position.listen((Duration pos) {
      if (!mounted || _isScrubbing || _activeSegment == null) {
        return;
      }
      final DateTime eventTime = _streamStartTime.add(pos);
      setState(() {
        _currentEventTime = eventTime;
        _needleTime = eventTime;
      });
    });

    _completedSub = _player.stream.completed.listen((bool completed) {
      if (completed && mounted) {
        _playNextSegment();
      }
    });

    _playingSub = _player.stream.playing.listen((bool playing) {
      if (mounted) {
        setState(() => _isPlaying = playing);
      }
    });

    _queryFilesForDate();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _completedSub?.cancel();
    _playingSub?.cancel();
    _proxyServer.stop();
    _player.dispose();
    super.dispose();
  }

  Future<void> _queryFilesForDate() async {
    setState(() {
      _isLoadingFiles = true;
      _errorMessage = null;
    });

    final DvripClient client = DvripClient(
      host: widget.device.host,
      port: widget.device.tcpPort,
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
      _isStartingStream = true;
      _errorMessage = null;
    });

    final Result<String> proxyRes = await _proxyServer.startSegmentProxy(
      device: widget.device,
      segment: segment,
      startFromTime:
          effectiveStart != segment.beginTime ? effectiveStart : null,
    );

    if (!mounted) {
      return;
    }

    if (proxyRes is Success<String>) {
      await _player.open(Media(proxyRes.value), play: true);
      if (_playbackSpeed != 1.0) {
        await _player.setRate(_playbackSpeed);
      }
      if (mounted) {
        setState(() => _isStartingStream = false);
      }
    } else if (proxyRes is Failure<String>) {
      setState(() {
        _isStartingStream = false;
        _errorMessage = proxyRes.message;
      });
    }
  }

  void _seekToTime(DateTime target) {
    if (_segments.isEmpty) {
      return;
    }

    // 1. Procura se target cai dentro de algum segmento
    RecordingSegment? match;
    for (final RecordingSegment seg in _segments) {
      if ((target.isAfter(seg.beginTime) ||
              target.isAtSameMomentAs(seg.beginTime)) &&
          (target.isBefore(seg.endTime) ||
              target.isAtSameMomentAs(seg.endTime))) {
        match = seg;
        break;
      }
    }

    if (match != null) {
      if (_activeSegment == match) {
        final Duration offset = target.difference(_streamStartTime);
        if (offset >= Duration.zero && offset <= match.duration) {
          _player.seek(offset);
          setState(() {
            _currentEventTime = target;
            _needleTime = target;
          });
          return;
        }
      }
      _playSegment(match, startFromTime: target);
      return;
    }

    // 2. Target está em um intervalo sem gravação: busca a próxima gravação
    RecordingSegment? nextSeg;
    for (final RecordingSegment seg in _segments) {
      if (seg.beginTime.isAfter(target)) {
        if (nextSeg == null || seg.beginTime.isBefore(nextSeg.beginTime)) {
          nextSeg = seg;
        }
      }
    }

    if (nextSeg != null) {
      final DateFormat tf = DateFormat('HH:mm:ss');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'Sem gravação às ${tf.format(target)}. Saltando para evento às ${tf.format(nextSeg.beginTime)}.',
          ),
        ),
      );
      _playSegment(nextSeg);
    } else if (_segments.isNotEmpty) {
      _playSegment(_segments.last);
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
    final DateTime target = _currentEventTime.add(delta);
    _seekToTime(target);
  }

  Future<void> _togglePlayPause() async {
    await _player.playOrPause();
  }

  Future<void> _cycleSpeed() async {
    final List<double> speeds = <double>[0.5, 1.0, 2.0, 4.0, 8.0];
    final int nextIdx = (speeds.indexOf(_playbackSpeed) + 1) % speeds.length;
    final double newSpeed = speeds[nextIdx];
    await _player.setRate(newSpeed);
    setState(() => _playbackSpeed = newSpeed);
  }

  void _zoomIn() {
    final List<TimelineZoomLevel> levels = TimelineZoomLevel.values;
    final int idx = levels.indexOf(_zoomLevel);
    if (idx < levels.length - 1) {
      setState(() => _zoomLevel = levels[idx + 1]);
    }
  }

  void _zoomOut() {
    final List<TimelineZoomLevel> levels = TimelineZoomLevel.values;
    final int idx = levels.indexOf(_zoomLevel);
    if (idx > 0) {
      setState(() => _zoomLevel = levels[idx - 1]);
    }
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
      return true;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('Reprodução Remota — ${widget.device.name}'),
      ),
      body: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final bool isLandscape =
              constraints.maxWidth > constraints.maxHeight;
          final double videoHeight = isLandscape
              ? (constraints.maxHeight * 0.44).clamp(180.0, 380.0)
              : constraints.maxWidth * 9.0 / 16.0;

          return Column(
            children: <Widget>[
              // Player de vídeo com overlay CCTV de alta fidelidade
              SizedBox(
                height: videoHeight,
                width: double.infinity,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      Container(
                        color: Colors.black,
                        child: SurveillanceZoomViewer(
                          key: ValueKey<String>('playback_zoom_${currentChannel.index}'),
                          badgeAlignment: Alignment.bottomCenter,
                          child: Video(
                            controller: _videoController,
                            controls: NoVideoControls,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      if (_isStartingStream)
                        const Center(
                          child: CircularProgressIndicator(
                            color: XmeyeColors.primary,
                          ),
                        ),

                      // Top Bar OSD: Sincronização explícita do horário do evento (Wall-clock Time)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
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
                                  width: 8,
                                  height: 8,
                                  decoration: const BoxDecoration(
                                    color: XmeyeColors.recordRed,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${currentChannel.codeLabel}: ${currentChannel.name}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const Spacer(),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: Colors.white24,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    '📅 ${dateFormatter.format(_currentEventTime)}  ⏰ ${timeFormatter.format(_currentEventTime)}',
                                    style: const TextStyle(
                                      color: Color(0xFF6FD26B),
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                if (_activeSegment != null) ...<Widget>[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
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
                                        fontSize: 9.5,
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

                // Bottom CCTV Controls Bar
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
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
                          tooltip: _isPlaying ? 'Pausar' : 'Reproduzir',
                          icon: Icon(
                            _isPlaying
                                ? Icons.pause_circle_outline_rounded
                                : Icons.play_circle_outline_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                          onPressed: _togglePlayPause,
                        ),
                        IconButton(
                          tooltip: 'Evento Anterior',
                          icon: const Icon(
                            Icons.skip_previous_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                          onPressed: _playPreviousSegment,
                        ),
                        IconButton(
                          tooltip: 'Voltar 10 segundos',
                          icon: const Icon(
                            Icons.replay_10_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          onPressed: () =>
                              _jumpOffset(const Duration(seconds: -10)),
                        ),
                        IconButton(
                          tooltip: 'Avançar 10 segundos',
                          icon: const Icon(
                            Icons.forward_10_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          onPressed: () =>
                              _jumpOffset(const Duration(seconds: 10)),
                        ),
                        IconButton(
                          tooltip: 'Próximo Evento',
                          icon: const Icon(
                            Icons.skip_next_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                          onPressed: _playNextSegment,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          timeFormatter.format(_currentEventTime),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                          ),
                        ),
                        if (_activeSegment != null)
                          Text(
                            ' / ${timeFormatter.format(_activeSegment!.endTime)}',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11,
                              fontFamily: 'monospace',
                            ),
                          ),
                        const Spacer(),
                        InkWell(
                          onTap: _cycleSpeed,
                          borderRadius: BorderRadius.circular(4),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white24,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '${_playbackSpeed}x',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

          // Barra de Data e Seleção de Canal (DevRemotePlayActivity)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: <Widget>[
                IconButton(
                  tooltip: 'Dia Anterior',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _shiftDay(-1),
                ),
                OutlinedButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today, size: 15),
                  label: Text(dateFormatter.format(_selectedDate)),
                ),
                IconButton(
                  tooltip: 'Próximo Dia',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => _shiftDay(1),
                ),
                const Spacer(),
                DropdownButton<int>(
                  value: _selectedChannel,
                  underline: const SizedBox.shrink(),
                  items: channels.map((ChannelEntity ch) {
                    return DropdownMenuItem<int>(
                      value: ch.index,
                      child: Text('${ch.codeLabel}: ${ch.name}'),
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
                IconButton(
                  tooltip: 'Recarregar Gravações',
                  icon: const Icon(Icons.refresh, color: XmeyeColors.primary),
                  onPressed: _queryFilesForDate,
                ),
              ],
            ),
          ),

          // Barra Superior da Linha do Tempo: Legenda de Cores e Níveis de Zoom
          Container(
            color: const Color(0xFF14161C),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
            child: Row(
              children: <Widget>[
                // Legenda de Cores compatível com RecordInfo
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
                const Spacer(),
                const Text(
                  'Zoom: ',
                  style: TextStyle(color: Colors.white60, fontSize: 11),
                ),
                IconButton(
                  tooltip: 'Diminuir Zoom (-)',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  icon: const Icon(Icons.zoom_out, color: Colors.white70, size: 18),
                  onPressed: _zoomOut,
                ),
                ...TimelineZoomLevel.values.map((TimelineZoomLevel lvl) {
                  final bool isCurrent = _zoomLevel == lvl;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: InkWell(
                      onTap: () => setState(() => _zoomLevel = lvl),
                      borderRadius: BorderRadius.circular(3),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? XmeyeColors.primary
                              : Colors.white12,
                          borderRadius: BorderRadius.circular(3),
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
                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  icon: const Icon(Icons.zoom_in, color: Colors.white70, size: 18),
                  onPressed: _zoomIn,
                ),
              ],
            ),
          ),

          // Linha do Tempo Interativa com Zoom e Needle Central
          Container(
            color: const Color(0xFF14161C),
            padding: const EdgeInsets.only(bottom: 6),
            child: Listener(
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
                onHorizontalDragStart: (_) {
                  _isScrubbing = true;
                },
                onHorizontalDragUpdate: (DragUpdateDetails details) {
                  final double renderWidth = context.size?.width ?? 400.0;
                  final double msPerPixel =
                      _zoomLevel.duration.inMilliseconds / renderWidth;
                  final int deltaMs = (-details.delta.dx * msPerPixel).round();
                  setState(() {
                    _needleTime = _needleTime.add(Duration(milliseconds: deltaMs));
                  });
                },
                onHorizontalDragEnd: (_) {
                  _isScrubbing = false;
                  _seekToTime(_needleTime);
                },
                onTapUp: (TapUpDetails details) {
                  final RenderBox? box =
                      context.findRenderObject() as RenderBox?;
                  final double width = box?.size.width ?? 400.0;
                  final double centerX = width / 2.0;
                  final double deltaX = details.localPosition.dx - centerX;
                  final double msPerPixel =
                      _zoomLevel.duration.inMilliseconds / width;
                  final int deltaMs = (deltaX * msPerPixel).round();
                  final DateTime target =
                      _needleTime.add(Duration(milliseconds: deltaMs));
                  _seekToTime(target);
                },
                child: SizedBox(
                  height: 52,
                  child: CustomPaint(
                    size: const Size(double.infinity, 52),
                    painter: _ZoomableTimelinePainter(
                      centerTime: _needleTime,
                      zoomLevel: _zoomLevel,
                      segments: _segments,
                      activeSegment: _activeSegment,
                    ),
                  ),
                ),
              ),
            ),
          ),

          if (_isLoadingFiles) const LinearProgressIndicator(),

          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                _errorMessage!,
                style: const TextStyle(color: XmeyeColors.recordRed),
              ),
            ),

          // Abas de Filtro de Eventos (Todos / Movimento / Contínuo)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: <Widget>[
                ChoiceChip(
                  label: Text('Todos (${_segments.length})'),
                  selected: _filterTypeIndex == 0,
                  onSelected: (bool sel) {
                    if (sel) {
                      setState(() => _filterTypeIndex = 0);
                    }
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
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
                const SizedBox(width: 8),
                ChoiceChip(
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
              ],
            ),
          ),

          // Lista de arquivos .h264 retornados por OPFileQuery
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
                      final RecordingSegment seg =
                          filteredSegments[filteredSegments.length - 1 - index];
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
                        color: isSelected
                            ? XmeyeColors.primary.withValues(alpha: 0.12)
                            : Colors.white,
                        child: ListTile(
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(eventIcon, color: badgeColor, size: 22),
                          ),
                          title: Row(
                            children: <Widget>[
                              Text(
                                '${timeFormatter.format(seg.beginTime)}  →  ${timeFormatter.format(seg.endTime)}',
                                style: TextStyle(
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: badgeColor.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  seg.type.label,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: badgeColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            'Duração: ${seg.duration.inMinutes} min ${seg.duration.inSeconds % 60} s  •  Tamanho: ${seg.sizeMegabytes.toStringAsFixed(1)} MB',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          trailing: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isSelected
                                  ? XmeyeColors.primary
                                  : XmeyeColors.background,
                              foregroundColor: isSelected
                                  ? Colors.white
                                  : XmeyeColors.textPrimary,
                            ),
                            onPressed: () => _playSegment(seg),
                            child: Text(isSelected ? 'Tocando' : 'Reproduzir'),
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
/// Suporta zoom contínuo em milissegundos, agulha centralizada (needle),
/// blocos de gravação coloridos (Movimento vs Contínuo) e graduação de tempo.
class _ZoomableTimelinePainter extends CustomPainter {
  final DateTime centerTime;
  final TimelineZoomLevel zoomLevel;
  final List<RecordingSegment> segments;
  final RecordingSegment? activeSegment;

  const _ZoomableTimelinePainter({
    required this.centerTime,
    required this.zoomLevel,
    required this.segments,
    required this.activeSegment,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double centerX = size.width / 2.0;
    final double totalMs = zoomLevel.duration.inMilliseconds.toDouble();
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

    // 1. Desenha os blocos de gravação coloridos (RecordInfo)
    for (final RecordingSegment seg in segments) {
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

      final Paint segPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;

      // Barra de gravação na metade inferior da régua
      const double barTop = 18.0;
      final double barHeight = size.height - barTop - 4.0;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(drawX1, barTop, drawX2 - drawX1, barHeight),
          const Radius.circular(2),
        ),
        segPaint,
      );

      // Destaque se for o segmento ativo
      if (activeSegment?.fileName == seg.fileName) {
        final Paint activeOutline = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(drawX1, barTop, drawX2 - drawX1, barHeight),
            const Radius.circular(2),
          ),
          activeOutline,
        );
      }
    }

    // 2. Desenha graduações e rótulos de tempo
    final DateTime visibleStart =
        centerTime.subtract(zoomLevel.duration ~/ 2);
    final DateTime visibleEnd = centerTime.add(zoomLevel.duration ~/ 2);

    final int minorStepSec = (zoomLevel.minorIntervalMinutes * 60).round();
    final int majorStepSec = (zoomLevel.majorIntervalMinutes * 60).round();

    final int startEpochSec = visibleStart.millisecondsSinceEpoch ~/ 1000;
    final int alignedStartSec =
        (startEpochSec ~/ minorStepSec) * minorStepSec;

    final Paint minorTickPaint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1.0;
    final Paint majorTickPaint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 1.5;

    for (int sec = alignedStartSec;
        sec <= (visibleEnd.millisecondsSinceEpoch ~/ 1000) + minorStepSec;
        sec += minorStepSec) {
      final DateTime tickTime =
          DateTime.fromMillisecondsSinceEpoch(sec * 1000);
      final double x = centerX +
          (tickTime.difference(centerTime).inMilliseconds * pixelsPerMs);

      if (x < -10 || x > size.width + 10) {
        continue;
      }

      final bool isMajor = (sec % majorStepSec) == 0;
      if (isMajor) {
        canvas.drawLine(Offset(x, 0), Offset(x, 14), majorTickPaint);

        final String label = DateFormat('HH:mm').format(tickTime);
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 9,
              fontFamily: 'monospace',
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2.0, 3));
      } else {
        canvas.drawLine(Offset(x, 0), Offset(x, 7), minorTickPaint);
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
        oldDelegate.zoomLevel != zoomLevel ||
        oldDelegate.segments != segments ||
        oldDelegate.activeSegment != activeSegment;
  }
}
