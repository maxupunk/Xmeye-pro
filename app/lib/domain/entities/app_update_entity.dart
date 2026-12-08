/// Versão semântica simplificada (`MAJOR.MINOR.PATCH`) usada para comparar
/// a versão instalada com a publicada.
class AppVersion implements Comparable<AppVersion> {
  final int major;
  final int minor;
  final int patch;

  const AppVersion(this.major, this.minor, this.patch);

  /// Aceita `1.2.3`, `v1.2.3`, `1.2.3+45` e `1.2.3-beta`. Retorna `null`
  /// quando o texto não contém uma versão reconhecível.
  static AppVersion? tryParse(String? raw) {
    if (raw == null) {
      return null;
    }
    final RegExpMatch? m =
        RegExp(r'(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(raw.trim());
    if (m == null) {
      return null;
    }
    return AppVersion(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.tryParse(m.group(3) ?? '') ?? 0,
    );
  }

  bool isNewerThan(AppVersion other) => compareTo(other) > 0;

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) {
      return major.compareTo(other.major);
    }
    if (minor != other.minor) {
      return minor.compareTo(other.minor);
    }
    return patch.compareTo(other.patch);
  }

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

/// Plataforma de destino de um pacote de atualização.
enum UpdatePlatform { android, windows, linux, unsupported }

/// Tipo do pacote publicado, que define como ele é instalado.
enum UpdatePackageKind { apk, windowsInstaller, windowsPortable, linuxArchive }

/// Arquivo anexado a uma versão publicada.
class UpdateAsset {
  final String name;
  final Uri downloadUrl;
  final int sizeBytes;

  const UpdateAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });
}

/// Pacote escolhido para a plataforma atual.
class UpdatePackage {
  final UpdateAsset asset;
  final UpdatePackageKind kind;

  const UpdatePackage({required this.asset, required this.kind});
}

/// Dados de uma versão publicada.
class AppUpdateInfo {
  final AppVersion version;
  final String tagName;
  final String releaseNotes;
  final Uri pageUrl;
  final DateTime? publishedAt;
  final bool mandatory;
  final List<UpdateAsset> assets;

  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.releaseNotes,
    required this.pageUrl,
    required this.publishedAt,
    required this.mandatory,
    required this.assets,
  });

  UpdateAsset? assetNamed(String name) {
    for (final UpdateAsset a in assets) {
      if (a.name == name) {
        return a;
      }
    }
    return null;
  }

  /// Seleciona o pacote adequado. No Windows, [portable] indica que o app em
  /// execução não foi instalado pelo Setup (não há desinstalador ao lado).
  UpdatePackage? packageFor(UpdatePlatform platform, {bool portable = false}) {
    UpdatePackage? pick(UpdatePackageKind kind, bool Function(String n) test) {
      for (final UpdateAsset a in assets) {
        if (test(a.name.toLowerCase())) {
          return UpdatePackage(asset: a, kind: kind);
        }
      }
      return null;
    }

    switch (platform) {
      case UpdatePlatform.android:
        return pick(UpdatePackageKind.apk, (String n) => n.endsWith('.apk'));
      case UpdatePlatform.windows:
        final UpdatePackage? setup = pick(
          UpdatePackageKind.windowsInstaller,
          (String n) => n.endsWith('-setup.exe'),
        );
        final UpdatePackage? zip = pick(
          UpdatePackageKind.windowsPortable,
          (String n) => n.contains('windows') && n.endsWith('.zip'),
        );
        return portable ? (zip ?? setup) : (setup ?? zip);
      case UpdatePlatform.linux:
        return pick(
          UpdatePackageKind.linuxArchive,
          (String n) => n.contains('linux') && n.endsWith('.tar.gz'),
        );
      case UpdatePlatform.unsupported:
        return null;
    }
  }
}

/// Resultado de uma verificação de atualização.
sealed class UpdateCheckOutcome {
  const UpdateCheckOutcome();
}

final class UpdateAvailable extends UpdateCheckOutcome {
  final AppUpdateInfo info;
  final AppVersion current;
  const UpdateAvailable(this.info, this.current);
}

final class UpToDate extends UpdateCheckOutcome {
  final AppVersion current;
  final AppVersion? latest;
  const UpToDate(this.current, this.latest);
}
