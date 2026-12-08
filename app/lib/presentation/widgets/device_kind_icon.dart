import 'package:material_ui/material_ui.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../domain/entities/device_kind.dart';

/// Mapeamento visual de [DeviceKind] mantido na camada de apresentação para que
/// o domínio permaneça independente do Flutter.
extension DeviceKindIcon on DeviceKind {
  IconData get icon => switch (this) {
    DeviceKind.nvr => Icons.dns_rounded,
    DeviceKind.dvr => Icons.dvr_rounded,
    DeviceKind.camera => Icons.videocam_rounded,
  };

  /// Cor de destaque: gravadores em azul primário, câmeras em azul claro.
  Color get accentColor =>
      isRecorder ? XmeyeColors.primary : XmeyeColors.onlineBlue;
}

/// Selo compacto "NVR • 8 canais" / "Câmera IP" reutilizado em listas e banners.
class DeviceKindBadge extends StatelessWidget {
  final DeviceKind kind;
  final int channelCount;

  const DeviceKindBadge({
    super.key,
    required this.kind,
    required this.channelCount,
  });

  @override
  Widget build(BuildContext context) {
    final String text = kind.isRecorder
        ? '${kind.label} • ${formatChannelCount(channelCount)}'
        : kind.label;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: kind.accentColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(kind.icon, size: 12, color: kind.accentColor),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: kind.accentColor,
            ),
          ),
        ],
      ),
    );
  }
}
