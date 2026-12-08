import 'package:flutter/material.dart';

import '../../domain/entities/device_kind.dart';

/// Mapeamento visual de [DeviceKind] mantido na camada de apresentação para que
/// o domínio permaneça independente do Flutter.
extension DeviceKindIcon on DeviceKind {
  IconData get icon => switch (this) {
    DeviceKind.nvr => Icons.dns_rounded,
    DeviceKind.dvr => Icons.dvr_rounded,
    DeviceKind.camera => Icons.videocam_rounded,
  };
}
