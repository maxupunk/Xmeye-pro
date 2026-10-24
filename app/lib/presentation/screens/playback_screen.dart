import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../data/network/rtsp_url_builder.dart';
import '../../domain/entities/device_entity.dart';

/// Tela de reprodução remota de gravações do NVR replicando `DevRemotePlayActivity`
/// (`OPFileQuery` `1440/1441` + `OPPlayBack` `1424/1420/1422` via `PlaybackProxyServer`).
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
  bool _isLoadingFiles = false;
  bool _isStartingStream = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedChannel = widget.initialChannelIndex.clamp(
      0,
      widget.device.channelCount - 1,
    );
    _player = Player();
    _videoController = VideoController(_player);
    _queryFilesForDate();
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
      setState(() {
        _segments = queryRes.value;
        _isLoadingFiles = false;
      });
      if (_segments.isNotEmpty && _activeSegment == null) {
        _playSegment(_segments.last);
      }
    } else if (queryRes is Failure<List<RecordingSegment>>) {
      setState(() {
        _isLoadingFiles = false;
        _errorMessage = queryRes.message;
      });
    }
  }

  Future<void> _playSegment(RecordingSegment segment) async {
    setState(() {
      _activeSegment = segment;
      _isStartingStream = true;
      _errorMessage = null;
    });

    final Result<String> proxyRes = await _proxyServer.startSegmentProxy(
      device: widget.device,
      segment: segment,
    );

    if (!mounted) {
      return;
    }

    if (proxyRes is Success<String>) {
      await _player.open(Media(proxyRes.value), play: true);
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
  void dispose() {
    _proxyServer.stop();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<ChannelEntity> channels = widget.device.effectiveChannels;
    final DateFormat dateFormatter = DateFormat('yyyy-MM-dd');
    final DateFormat timeFormatter = DateFormat('HH:mm:ss');

    return Scaffold(
      appBar: AppBar(
        title: Text('Reprodução Remota — ${widget.device.name}'),
      ),
      body: Column(
        children: <Widget>[
          // Player de vídeo superior
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Container(
                  color: Colors.black,
                  child: Video(
                    controller: _videoController,
                    fit: BoxFit.contain,
                  ),
                ),
                if (_isStartingStream)
                  const Center(
                    child: CircularProgressIndicator(
                      color: XmeyeColors.primary,
                    ),
                  ),
                if (_activeSegment != null)
                  Positioned(
                    left: 10,
                    top: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'CH-${_selectedChannel + 1} • '
                        '${timeFormatter.format(_activeSegment!.beginTime)} - '
                        '${timeFormatter.format(_activeSegment!.endTime)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // Barra de Data e Canal (DevRemotePlayActivity)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: <Widget>[
                IconButton(
                  tooltip: 'Dia Anterior',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _shiftDay(-1),
                ),
                OutlinedButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today, size: 16),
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

          // Linha do Tempo Visual de 24h (00:00 .. 23:59)
          Container(
            color: XmeyeColors.monitorDarkBg,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: const <Widget>[
                    Text('00:00', style: TextStyle(color: Colors.white60, fontSize: 10)),
                    Text('06:00', style: TextStyle(color: Colors.white60, fontSize: 10)),
                    Text('12:00', style: TextStyle(color: Colors.white60, fontSize: 10)),
                    Text('18:00', style: TextStyle(color: Colors.white60, fontSize: 10)),
                    Text('24:00', style: TextStyle(color: Colors.white60, fontSize: 10)),
                  ],
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 24,
                  child: CustomPaint(
                    painter: _Timeline24hPainter(
                      segments: _segments,
                      activeSegment: _activeSegment,
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (_isLoadingFiles) const LinearProgressIndicator(),

          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _errorMessage!,
                style: const TextStyle(color: XmeyeColors.recordRed),
              ),
            ),

          // Lista de arquivos .h264 retornados por OPFileQuery
          Expanded(
            child: _segments.isEmpty && !_isLoadingFiles
                ? const Center(
                    child: Text(
                      'Nenhuma gravação encontrada neste dia para este canal.',
                      style: TextStyle(color: XmeyeColors.textSecondary),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: _segments.length,
                    itemBuilder: (BuildContext context, int index) {
                      final RecordingSegment seg =
                          _segments[_segments.length - 1 - index];
                      final bool isSelected =
                          _activeSegment?.fileName == seg.fileName;
                      return Card(
                        color: isSelected
                            ? XmeyeColors.primary.withValues(alpha: 0.1)
                            : Colors.white,
                        child: ListTile(
                          leading: Icon(
                            isSelected
                                ? Icons.play_circle_fill
                                : Icons.video_file_outlined,
                            color: isSelected
                                ? XmeyeColors.primary
                                : XmeyeColors.textSecondary,
                            size: 30,
                          ),
                          title: Text(
                            '${timeFormatter.format(seg.beginTime)}  →  ${timeFormatter.format(seg.endTime)}',
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            'Duração: ${seg.duration.inMinutes} min  •  Tamanho: ${seg.sizeMegabytes.toStringAsFixed(1)} MB\n${seg.fileName}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          isThreeLine: true,
                          trailing: ElevatedButton(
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
      ),
    );
  }
}

class _Timeline24hPainter extends CustomPainter {
  final List<RecordingSegment> segments;
  final RecordingSegment? activeSegment;

  const _Timeline24hPainter({
    required this.segments,
    required this.activeSegment,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final Paint bgPaint = Paint()
      ..color = Colors.white12
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(4),
      ),
      bgPaint,
    );

    final Paint recPaint = Paint()
      ..color = XmeyeColors.onlineBlue
      ..style = PaintingStyle.fill;
    final Paint activePaint = Paint()
      ..color = XmeyeColors.recordRed
      ..style = PaintingStyle.fill;

    const double totalSecondsInDay = 86400.0;
    for (final RecordingSegment seg in segments) {
      final int startSec =
          seg.beginTime.hour * 3600 +
          seg.beginTime.minute * 60 +
          seg.beginTime.second;
      final int endSec =
          seg.endTime.hour * 3600 +
          seg.endTime.minute * 60 +
          seg.endTime.second;
      final double x1 =
          (startSec / totalSecondsInDay).clamp(0.0, 1.0) * size.width;
      final double x2 =
          (endSec / totalSecondsInDay).clamp(0.0, 1.0) * size.width;
      final double width = (x2 - x1) < 2.0 ? 2.0 : (x2 - x1);

      final bool isCurrent = activeSegment?.fileName == seg.fileName;
      canvas.drawRect(
        Rect.fromLTWH(x1, 2, width, size.height - 4),
        isCurrent ? activePaint : recPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _Timeline24hPainter oldDelegate) {
    return oldDelegate.segments != segments ||
        oldDelegate.activeSegment != activeSegment;
  }
}

