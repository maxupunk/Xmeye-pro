import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/result.dart';
import '../../domain/entities/app_update_entity.dart';

/// Progresso de download: [received] de [total] bytes (`total` pode ser 0).
typedef DownloadProgress = void Function(int received, int total);

/// Resultado da etapa de instalação.
enum InstallOutcome {
  /// O instalador foi iniciado; no desktop o app será encerrado em seguida.
  started,

  /// Android: o usuário precisa liberar "instalar apps desconhecidos".
  permissionRequired,
}

/// Baixa, valida e instala um pacote de atualização na plataforma atual.
class AppUpdateInstaller {
  static const MethodChannel _channel =
      MethodChannel('xmeye_local_pro/updater');

  static UpdatePlatform get currentPlatform {
    if (Platform.isAndroid) {
      return UpdatePlatform.android;
    }
    if (Platform.isWindows) {
      return UpdatePlatform.windows;
    }
    if (Platform.isLinux) {
      return UpdatePlatform.linux;
    }
    return UpdatePlatform.unsupported;
  }

  static Directory get _appDir => File(Platform.resolvedExecutable).parent;

  /// No Windows, o Setup (Inno) deixa `unins000.exe` ao lado do executável.
  /// Sem ele, o app está rodando a partir do pacote portátil (.zip).
  static bool get isWindowsPortable =>
      Platform.isWindows &&
      !File('${_appDir.path}${Platform.pathSeparator}unins000.exe')
          .existsSync();

  UpdatePackage? packageFor(AppUpdateInfo info) =>
      info.packageFor(currentPlatform, portable: isWindowsPortable);

  /// Baixa o pacote para a pasta temporária do app e confere o SHA-256
  /// quando [expectedSha256] é informado.
  Future<Result<File>> download(
    UpdatePackage package, {
    String? expectedSha256,
    DownloadProgress? onProgress,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    IOSink? sink;
    try {
      final Directory tmp = await getTemporaryDirectory();
      final Directory dir =
          Directory('${tmp.path}${Platform.pathSeparator}updates');
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
      await dir.create(recursive: true);

      final String safeName =
          package.asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._+-]'), '_');
      final File target = File('${dir.path}${Platform.pathSeparator}$safeName');
      final File partial = File('${target.path}.part');

      final HttpClientRequest req =
          await client.getUrl(package.asset.downloadUrl).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'XMEye-Local-Pro-Updater');
      final HttpClientResponse res = await req.close().timeout(timeout);
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        return Failure<File>('Download falhou (HTTP ${res.statusCode}).');
      }

      final int total = res.contentLength > 0
          ? res.contentLength
          : package.asset.sizeBytes;
      int received = 0;
      sink = partial.openWrite();
      await for (final List<int> chunk in res.timeout(timeout)) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (package.asset.sizeBytes > 0 && received != package.asset.sizeBytes) {
        await _tryDelete(partial);
        return Failure<File>(
          'Download incompleto ($received de ${package.asset.sizeBytes} bytes).',
        );
      }

      if (expectedSha256 != null) {
        final Digest digest = await sha256.bind(partial.openRead()).first;
        if (digest.toString() != expectedSha256.toLowerCase()) {
          await _tryDelete(partial);
          return const Failure<File>(
            'O arquivo baixado não confere com o hash SHA-256 publicado. '
            'A atualização foi cancelada por segurança.',
          );
        }
      }

      return Success<File>(await partial.rename(target.path));
    } on TimeoutException catch (e) {
      return Failure<File>('Tempo esgotado durante o download.', e);
    } on SocketException catch (e) {
      return Failure<File>('Conexão perdida durante o download.', e);
    } on FileSystemException catch (e) {
      return Failure<File>('Erro ao gravar o arquivo: ${e.message}', e);
    } catch (e) {
      return Failure<File>('Erro inesperado no download.', e);
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close(force: true);
    }
  }

  /// Inicia a instalação do arquivo baixado. No desktop, o chamador deve
  /// encerrar o aplicativo quando o resultado for [InstallOutcome.started].
  Future<Result<InstallOutcome>> install(
    File file,
    UpdatePackageKind kind,
  ) async {
    try {
      switch (kind) {
        case UpdatePackageKind.apk:
          return await _installApk(file);
        case UpdatePackageKind.windowsInstaller:
          return await _runWindowsSetup(file);
        case UpdatePackageKind.windowsPortable:
          return await _replaceWindowsPortable(file);
        case UpdatePackageKind.linuxArchive:
          return await _replaceLinuxBundle(file);
      }
    } on PlatformException catch (e) {
      return Failure<InstallOutcome>(
        'Falha ao abrir o instalador: ${e.message ?? e.code}',
        e,
      );
    } on ProcessException catch (e) {
      return Failure<InstallOutcome>(
        'Falha ao iniciar o instalador: ${e.message}',
        e,
      );
    } catch (e) {
      return Failure<InstallOutcome>('Erro inesperado na instalação.', e);
    }
  }

  Future<Result<InstallOutcome>> _installApk(File apk) async {
    final String? status =
        await _channel.invokeMethod<String>('installApk', <String, String>{
      'path': apk.path,
    });
    if (status == 'permission_required') {
      return const Success<InstallOutcome>(InstallOutcome.permissionRequired);
    }
    if (status == 'started') {
      return const Success<InstallOutcome>(InstallOutcome.started);
    }
    return Failure<InstallOutcome>(
      'Resposta inesperada do instalador Android: $status',
    );
  }

  Future<Result<InstallOutcome>> _runWindowsSetup(File setup) async {
    final String appDir = _appDir.path.toLowerCase();
    final String programFiles =
        (Platform.environment['ProgramFiles'] ?? r'C:\Program Files')
            .toLowerCase();
    final String programFilesX86 =
        (Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)')
            .toLowerCase();
    final bool allUsers =
        appDir.startsWith(programFiles) || appDir.startsWith(programFilesX86);

    await Process.start(
      setup.path,
      <String>[
        '/SILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/CLOSEAPPLICATIONS',
        if (allUsers) '/ALLUSERS' else '/CURRENTUSER',
      ],
      mode: ProcessStartMode.detached,
    );
    return const Success<InstallOutcome>(InstallOutcome.started);
  }

  Future<Result<InstallOutcome>> _replaceWindowsPortable(File zip) async {
    final Directory dir = _appDir;
    if (!await _isWritable(dir)) {
      return const Failure<InstallOutcome>(
        'Sem permissão de escrita na pasta do aplicativo. '
        'Baixe a nova versão manualmente.',
      );
    }
    final File script = File(
      '${zip.parent.path}${Platform.pathSeparator}apply_update.ps1',
    );
    await script.writeAsString(r'''
param([int]$AppPid, [string]$Zip, [string]$Dir, [string]$Exe)
$ErrorActionPreference = 'Stop'
try { Wait-Process -Id $AppPid -Timeout 60 -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 800
Expand-Archive -Path $Zip -DestinationPath $Dir -Force
Start-Process -FilePath $Exe -WorkingDirectory $Dir
''');
    await Process.start(
      'powershell.exe',
      <String>[
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
        '-AppPid',
        '$pid',
        '-Zip',
        zip.path,
        '-Dir',
        dir.path,
        '-Exe',
        Platform.resolvedExecutable,
      ],
      mode: ProcessStartMode.detached,
    );
    return const Success<InstallOutcome>(InstallOutcome.started);
  }

  Future<Result<InstallOutcome>> _replaceLinuxBundle(File archive) async {
    final Directory dir = _appDir;
    if (!await _isWritable(dir)) {
      return const Failure<InstallOutcome>(
        'Sem permissão de escrita na pasta do aplicativo. '
        'Baixe a nova versão manualmente.',
      );
    }
    const String script = r'''
while kill -0 "$1" 2>/dev/null; do sleep 0.5; done
tar -xzf "$2" -C "$3" && exec "$4"
''';
    await Process.start(
      '/bin/sh',
      <String>[
        '-c',
        script,
        'xmeye-updater',
        '$pid',
        archive.path,
        dir.path,
        Platform.resolvedExecutable,
      ],
      mode: ProcessStartMode.detached,
    );
    return const Success<InstallOutcome>(InstallOutcome.started);
  }

  /// Abre a página da versão no navegador padrão.
  static Future<bool> openInBrowser(Uri url) async {
    try {
      if (Platform.isAndroid) {
        final bool? ok = await _channel
            .invokeMethod<bool>('openUrl', <String, String>{'url': '$url'});
        return ok ?? false;
      }
      if (Platform.isWindows) {
        await Process.start(
          'rundll32',
          <String>['url.dll,FileProtocolHandler', '$url'],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isLinux) {
        await Process.start(
          'xdg-open',
          <String>['$url'],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', <String>['$url'],
            mode: ProcessStartMode.detached);
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static Future<bool> _isWritable(Directory dir) async {
    final File probe = File(
      '${dir.path}${Platform.pathSeparator}.xmeye_write_test',
    );
    try {
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _tryDelete(File f) async {
    try {
      if (f.existsSync()) {
        await f.delete();
      }
    } catch (_) {}
  }
}
