import 'device_entity.dart';

/// Modo de exibição padrão para câmeras de lente dupla (dois sensores ópticos empilhados).
enum DualLensMode {
  doubleHeight('2x Altura (Recomendado)', 'Ocupa a coluna inteira do mosaico preservando a geometria vertical'),
  splitLenses('Dividir em 2 Telas 16:9', 'Separa o fluxo em lente superior e inferior em duas células independentes'),
  naturalFit('Ajuste Proporcional', 'Mantém a proporção nativa centralizada dentro da célula padrão');

  final String label;
  final String description;
  const DualLensMode(this.label, this.description);
}

/// Nível de zoom padrão para a linha do tempo de reprodução remota.
enum PlaybackZoomOption {
  zoom24h('24 Horas'),
  zoom12h('12 Horas'),
  zoom4h('4 Horas'),
  zoom1h('1 Hora (Recomendado)'),
  zoom30m('30 Minutos'),
  zoom10m('10 Minutos');

  final String label;
  const PlaybackZoomOption(this.label);
}

/// Entidade contendo todas as configurações e preferências do programa.
class AppSettingsEntity {
  final int defaultGridCount;
  final StreamQuality gridStreamQuality;
  final StreamQuality singleStreamQuality;
  final DualLensMode dualLensMode;
  final bool autoAudioOnSelect;
  final int dvripTimeoutSeconds;
  final int keepAliveSeconds;
  final int lanDiscoveryTimeoutMs;
  final PlaybackZoomOption defaultPlaybackZoom;
  final int defaultPlaybackFilter; // 0 = Todos, 1 = Movimento, 2 = Regular
  /// Consulta o GitHub Releases ao abrir o app para oferecer novas versões.
  final bool autoCheckUpdates;

  const AppSettingsEntity({
    this.defaultGridCount = 4,
    this.gridStreamQuality = StreamQuality.sdExtra,
    this.singleStreamQuality = StreamQuality.hdMain,
    this.dualLensMode = DualLensMode.doubleHeight,
    this.autoAudioOnSelect = false,
    this.dvripTimeoutSeconds = 5,
    this.keepAliveSeconds = 12,
    this.lanDiscoveryTimeoutMs = 2200,
    this.defaultPlaybackZoom = PlaybackZoomOption.zoom1h,
    this.defaultPlaybackFilter = 0,
    this.autoCheckUpdates = true,
  });

  AppSettingsEntity copyWith({
    int? defaultGridCount,
    StreamQuality? gridStreamQuality,
    StreamQuality? singleStreamQuality,
    DualLensMode? dualLensMode,
    bool? autoAudioOnSelect,
    int? dvripTimeoutSeconds,
    int? keepAliveSeconds,
    int? lanDiscoveryTimeoutMs,
    PlaybackZoomOption? defaultPlaybackZoom,
    int? defaultPlaybackFilter,
    bool? autoCheckUpdates,
  }) {
    return AppSettingsEntity(
      defaultGridCount: defaultGridCount ?? this.defaultGridCount,
      gridStreamQuality: gridStreamQuality ?? this.gridStreamQuality,
      singleStreamQuality: singleStreamQuality ?? this.singleStreamQuality,
      dualLensMode: dualLensMode ?? this.dualLensMode,
      autoAudioOnSelect: autoAudioOnSelect ?? this.autoAudioOnSelect,
      dvripTimeoutSeconds: dvripTimeoutSeconds ?? this.dvripTimeoutSeconds,
      keepAliveSeconds: keepAliveSeconds ?? this.keepAliveSeconds,
      lanDiscoveryTimeoutMs:
          lanDiscoveryTimeoutMs ?? this.lanDiscoveryTimeoutMs,
      defaultPlaybackZoom: defaultPlaybackZoom ?? this.defaultPlaybackZoom,
      defaultPlaybackFilter:
          defaultPlaybackFilter ?? this.defaultPlaybackFilter,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'defaultGridCount': defaultGridCount,
    'gridStreamQuality': gridStreamQuality.index,
    'singleStreamQuality': singleStreamQuality.index,
    'dualLensMode': dualLensMode.name,
    'autoAudioOnSelect': autoAudioOnSelect,
    'dvripTimeoutSeconds': dvripTimeoutSeconds,
    'keepAliveSeconds': keepAliveSeconds,
    'lanDiscoveryTimeoutMs': lanDiscoveryTimeoutMs,
    'defaultPlaybackZoom': defaultPlaybackZoom.name,
    'defaultPlaybackFilter': defaultPlaybackFilter,
    'autoCheckUpdates': autoCheckUpdates,
  };

  factory AppSettingsEntity.fromJson(Map<String, dynamic> json) {
    int gridCount = 4;
    if (json['defaultGridCount'] is int) {
      final int c = json['defaultGridCount'] as int;
      if (c == 1 || c == 4 || c == 9 || c == 16) {
        gridCount = c;
      }
    }

    final StreamQuality gridQuality = json['gridStreamQuality'] == 0
        ? StreamQuality.hdMain
        : StreamQuality.sdExtra;

    final StreamQuality singleQuality = json['singleStreamQuality'] == 1
        ? StreamQuality.sdExtra
        : StreamQuality.hdMain;

    DualLensMode dualMode = DualLensMode.doubleHeight;
    if (json['dualLensMode'] is String) {
      for (final DualLensMode m in DualLensMode.values) {
        if (m.name == json['dualLensMode']) {
          dualMode = m;
          break;
        }
      }
    }

    PlaybackZoomOption zoom = PlaybackZoomOption.zoom1h;
    if (json['defaultPlaybackZoom'] is String) {
      for (final PlaybackZoomOption z in PlaybackZoomOption.values) {
        if (z.name == json['defaultPlaybackZoom']) {
          zoom = z;
          break;
        }
      }
    }

    return AppSettingsEntity(
      defaultGridCount: gridCount,
      gridStreamQuality: gridQuality,
      singleStreamQuality: singleQuality,
      dualLensMode: dualMode,
      autoAudioOnSelect: json['autoAudioOnSelect'] is bool
          ? json['autoAudioOnSelect'] as bool
          : false,
      dvripTimeoutSeconds: json['dvripTimeoutSeconds'] is int
          ? (json['dvripTimeoutSeconds'] as int).clamp(3, 15)
          : 5,
      keepAliveSeconds: json['keepAliveSeconds'] is int
          ? (json['keepAliveSeconds'] as int).clamp(6, 30)
          : 12,
      lanDiscoveryTimeoutMs: json['lanDiscoveryTimeoutMs'] is int
          ? (json['lanDiscoveryTimeoutMs'] as int).clamp(1000, 6000)
          : 2200,
      defaultPlaybackZoom: zoom,
      defaultPlaybackFilter: json['defaultPlaybackFilter'] is int
          ? (json['defaultPlaybackFilter'] as int).clamp(0, 2)
          : 0,
      autoCheckUpdates: json['autoCheckUpdates'] is bool
          ? json['autoCheckUpdates'] as bool
          : true,
    );
  }
}

