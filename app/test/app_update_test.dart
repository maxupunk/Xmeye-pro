import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/data/update/github_release_service.dart';
import 'package:xmeye_local_pro/domain/entities/app_settings_entity.dart';
import 'package:xmeye_local_pro/domain/entities/app_update_entity.dart';

Map<String, dynamic> _release({
  String tag = 'v1.2.0',
  String body = 'Correções',
  bool prerelease = false,
}) {
  Map<String, dynamic> asset(String name) => <String, dynamic>{
        'name': name,
        'browser_download_url': 'https://github.com/o/r/releases/download/$tag/$name',
        'size': 100,
      };
  return <String, dynamic>{
    'tag_name': tag,
    'body': body,
    'draft': false,
    'prerelease': prerelease,
    'html_url': 'https://github.com/o/r/releases/tag/$tag',
    'published_at': '2026-12-01T10:00:00Z',
    'assets': <Map<String, dynamic>>[
      asset('XMEye-Local-Pro-v1.2.0.apk'),
      asset('XMEye-Local-Pro-v1.2.0-Setup.exe'),
      asset('XMEye-Local-Pro-v1.2.0-Windows-x64-Portable.zip'),
      asset('XMEye-Local-Pro-v1.2.0-Linux-x64.tar.gz'),
      asset('checksums.txt'),
      <String, dynamic>{'name': 'inseguro.apk', 'browser_download_url': 'http://x/y.apk'},
    ],
  };
}

void main() {
  group('AppVersion', () {
    test('interpreta formatos comuns', () {
      expect(AppVersion.tryParse('v1.2.3'), const AppVersion(1, 2, 3));
      expect(AppVersion.tryParse('1.2.3+45'), const AppVersion(1, 2, 3));
      expect(AppVersion.tryParse('2.0'), const AppVersion(2, 0, 0));
      expect(AppVersion.tryParse('sem versão'), isNull);
      expect(AppVersion.tryParse(null), isNull);
    });

    test('compara numericamente e não como texto', () {
      expect(const AppVersion(1, 10, 0).isNewerThan(const AppVersion(1, 9, 9)), isTrue);
      expect(const AppVersion(1, 0, 0).isNewerThan(const AppVersion(1, 0, 0)), isFalse);
      expect(const AppVersion(0, 9, 0).isNewerThan(const AppVersion(1, 0, 0)), isFalse);
    });
  });

  group('GithubReleaseService.parseRelease', () {
    test('lê versão, notas e somente anexos HTTPS', () {
      final AppUpdateInfo info = GithubReleaseService.parseRelease(_release())!;
      expect(info.version, const AppVersion(1, 2, 0));
      expect(info.mandatory, isFalse);
      expect(info.assets.length, 5);
      expect(info.assets.any((UpdateAsset a) => a.name == 'inseguro.apk'), isFalse);
    });

    test('marcador [obrigatoria] torna a atualização obrigatória e some das notas', () {
      final AppUpdateInfo info = GithubReleaseService.parseRelease(
        _release(body: '[OBRIGATORIA]\nCorrige login'),
      )!;
      expect(info.mandatory, isTrue);
      expect(info.releaseNotes, 'Corrige login');
    });

    test('ignora pré-lançamentos e tags inválidas', () {
      expect(GithubReleaseService.parseRelease(_release(prerelease: true)), isNull);
      expect(GithubReleaseService.parseRelease(_release(tag: 'latest')), isNull);
      expect(GithubReleaseService.parseRelease(<String, dynamic>{}), isNull);
    });
  });

  group('Seleção do pacote por plataforma', () {
    final AppUpdateInfo info = GithubReleaseService.parseRelease(_release())!;

    test('Android usa o APK', () {
      final UpdatePackage pkg = info.packageFor(UpdatePlatform.android)!;
      expect(pkg.kind, UpdatePackageKind.apk);
    });

    test('Windows instalado usa o Setup e portátil usa o ZIP', () {
      expect(info.packageFor(UpdatePlatform.windows)!.kind,
          UpdatePackageKind.windowsInstaller);
      expect(info.packageFor(UpdatePlatform.windows, portable: true)!.kind,
          UpdatePackageKind.windowsPortable);
    });

    test('Linux usa o tar.gz e plataformas sem pacote retornam null', () {
      expect(info.packageFor(UpdatePlatform.linux)!.kind,
          UpdatePackageKind.linuxArchive);
      expect(info.packageFor(UpdatePlatform.unsupported), isNull);
    });
  });

  group('checksums.txt', () {
    test('lê linhas no formato sha256sum e ignora comentários', () {
      final String a = 'a' * 64;
      final String b = 'B' * 64;
      final Map<String, String> map = GithubReleaseService.parseChecksums(
        '# comentário\n$a  app.apk\n$b *setup.exe\nlinha inválida\n',
      );
      expect(map, <String, String>{'app.apk': a, 'setup.exe': 'b' * 64});
    });
  });

  group('Verificação com versão instalada', () {
    test('versão instalada inválida gera falha controlada', () async {
      final GithubReleaseService svc = GithubReleaseService(
        currentVersionProvider: () async => 'desconhecida',
      );
      expect((await svc.check()).isFailure, isTrue);
    });
  });

  test('preferência de verificação automática é persistida', () {
    const AppSettingsEntity s = AppSettingsEntity();
    expect(s.autoCheckUpdates, isTrue);
    final AppSettingsEntity off = s.copyWith(autoCheckUpdates: false);
    expect(AppSettingsEntity.fromJson(off.toJson()).autoCheckUpdates, isFalse);
    expect(AppSettingsEntity.fromJson(<String, dynamic>{}).autoCheckUpdates, isTrue);
  });
}
