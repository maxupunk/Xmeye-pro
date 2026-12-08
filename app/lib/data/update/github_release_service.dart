import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

import '../../core/config/app_release_config.dart';
import '../../core/utils/result.dart';
import '../../domain/entities/app_update_entity.dart';

/// Consulta o GitHub Releases para descobrir se existe versão mais nova.
///
/// Só faz requisições HTTPS de leitura à API pública; nenhum dado do
/// usuário ou dos gravadores é enviado.
class GithubReleaseService {
  final Uri latestReleaseApi;
  final Duration timeout;
  final Future<String> Function() _currentVersionProvider;

  GithubReleaseService({
    Uri? latestReleaseApi,
    this.timeout = const Duration(seconds: 12),
    Future<String> Function()? currentVersionProvider,
  })  : latestReleaseApi = latestReleaseApi ?? AppReleaseConfig.latestReleaseApi,
        _currentVersionProvider =
            currentVersionProvider ?? _readInstalledVersion;

  static Future<String> _readInstalledVersion() async {
    final PackageInfo info = await PackageInfo.fromPlatform();
    return info.version;
  }

  /// Versão em execução, lida dos metadados do pacote.
  Future<AppVersion?> currentVersion() async {
    try {
      return AppVersion.tryParse(await _currentVersionProvider());
    } catch (_) {
      return null;
    }
  }

  Future<Result<UpdateCheckOutcome>> check() async {
    final AppVersion? current = await currentVersion();
    if (current == null) {
      return const Failure<UpdateCheckOutcome>(
        'Não foi possível ler a versão instalada do aplicativo.',
      );
    }

    final Result<Map<String, dynamic>> json = await _getJson(latestReleaseApi);
    switch (json) {
      case Failure<Map<String, dynamic>>(message: final String m, cause: final Object? c):
        return Failure<UpdateCheckOutcome>(m, c);
      case Success<Map<String, dynamic>>(value: final Map<String, dynamic> body):
        final AppUpdateInfo? info = parseRelease(body);
        if (info == null) {
          return const Failure<UpdateCheckOutcome>(
            'Resposta de versão inválida recebida do servidor.',
          );
        }
        if (info.version.isNewerThan(current)) {
          return Success<UpdateCheckOutcome>(UpdateAvailable(info, current));
        }
        return Success<UpdateCheckOutcome>(UpToDate(current, info.version));
    }
  }

  /// Converte o JSON de `releases/latest` em [AppUpdateInfo].
  static AppUpdateInfo? parseRelease(Map<String, dynamic> body) {
    if (body['draft'] == true || body['prerelease'] == true) {
      return null;
    }
    final Object? tag = body['tag_name'];
    if (tag is! String) {
      return null;
    }
    final AppVersion? version = AppVersion.tryParse(tag);
    if (version == null) {
      return null;
    }

    final String notes = body['body'] is String ? body['body'] as String : '';
    final String lowerNotes = notes.toLowerCase();
    final bool mandatory =
        AppReleaseConfig.mandatoryMarkers.any(lowerNotes.contains);

    final List<UpdateAsset> assets = <UpdateAsset>[];
    final Object? rawAssets = body['assets'];
    if (rawAssets is List) {
      for (final Object? item in rawAssets) {
        if (item is! Map) {
          continue;
        }
        final Object? name = item['name'];
        final Object? url = item['browser_download_url'];
        final Object? size = item['size'];
        if (name is! String || url is! String) {
          continue;
        }
        final Uri? uri = Uri.tryParse(url);
        if (uri == null || uri.scheme != 'https') {
          continue;
        }
        assets.add(UpdateAsset(
          name: name,
          downloadUrl: uri,
          sizeBytes: size is int ? size : 0,
        ));
      }
    }

    final Object? html = body['html_url'];
    final Object? published = body['published_at'];
    return AppUpdateInfo(
      version: version,
      tagName: tag,
      releaseNotes: _stripMarkers(notes),
      pageUrl: (html is String ? Uri.tryParse(html) : null) ??
          AppReleaseConfig.releasesPage,
      publishedAt:
          published is String ? DateTime.tryParse(published)?.toLocal() : null,
      mandatory: mandatory,
      assets: assets,
    );
  }

  static String _stripMarkers(String notes) {
    String out = notes;
    for (final String marker in AppReleaseConfig.mandatoryMarkers) {
      out = out.replaceAll(RegExp(RegExp.escape(marker), caseSensitive: false), '');
    }
    return out.trim();
  }

  /// Lê o `checksums.txt` da versão (`<sha256>  <arquivo>` por linha).
  /// Retorna mapa vazio quando o arquivo não foi publicado.
  Future<Map<String, String>> fetchChecksums(AppUpdateInfo info) async {
    final UpdateAsset? asset =
        info.assetNamed(AppReleaseConfig.checksumsAssetName);
    if (asset == null) {
      return <String, String>{};
    }
    final Result<String> text = await _getText(asset.downloadUrl);
    final String? content = text.dataOrNull;
    if (content == null) {
      return <String, String>{};
    }
    return parseChecksums(content);
  }

  static Map<String, String> parseChecksums(String content) {
    final Map<String, String> map = <String, String>{};
    for (final String rawLine in const LineSplitter().convert(content)) {
      final String line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }
      final RegExpMatch? m =
          RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line);
      if (m != null) {
        map[m.group(2)!.trim()] = m.group(1)!.toLowerCase();
      }
    }
    return map;
  }

  Future<Result<Map<String, dynamic>>> _getJson(Uri uri) async {
    final Result<String> text = await _getText(
      uri,
      accept: 'application/vnd.github+json',
    );
    switch (text) {
      case Failure<String>(message: final String m, cause: final Object? c):
        return Failure<Map<String, dynamic>>(m, c);
      case Success<String>(value: final String body):
        try {
          final Object? decoded = jsonDecode(body);
          if (decoded is Map<String, dynamic>) {
            return Success<Map<String, dynamic>>(decoded);
          }
          return const Failure<Map<String, dynamic>>(
            'Formato de resposta inesperado.',
          );
        } on FormatException catch (e) {
          return Failure<Map<String, dynamic>>('JSON inválido.', e);
        }
    }
  }

  Future<Result<String>> _getText(Uri uri, {String? accept}) async {
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    try {
      final HttpClientRequest req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'XMEye-Local-Pro-Updater');
      if (accept != null) {
        req.headers.set(HttpHeaders.acceptHeader, accept);
      }
      final HttpClientResponse res = await req.close().timeout(timeout);
      final String body =
          await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode == HttpStatus.notFound) {
        return const Failure<String>('Nenhuma versão publicada ainda.');
      }
      if (res.statusCode == HttpStatus.forbidden ||
          res.statusCode == HttpStatus.tooManyRequests) {
        return const Failure<String>(
          'Limite de consultas do GitHub atingido. Tente mais tarde.',
        );
      }
      if (res.statusCode != HttpStatus.ok) {
        return Failure<String>('Servidor respondeu HTTP ${res.statusCode}.');
      }
      return Success<String>(body);
    } on TimeoutException catch (e) {
      return Failure<String>('Tempo esgotado ao consultar atualizações.', e);
    } on SocketException catch (e) {
      return Failure<String>('Sem conexão com a internet.', e);
    } on HandshakeException catch (e) {
      return Failure<String>('Falha na conexão segura (TLS).', e);
    } on HttpException catch (e) {
      return Failure<String>('Erro HTTP: ${e.message}', e);
    } catch (e) {
      return Failure<String>('Erro inesperado ao verificar atualizações.', e);
    } finally {
      client.close(force: true);
    }
  }
}
