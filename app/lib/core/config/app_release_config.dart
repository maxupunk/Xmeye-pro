/// Configuração do canal de distribuição de versões (GitHub Releases).
///
/// O repositório pode ser sobrescrito na compilação, útil para forks:
/// `flutter build apk --dart-define=UPDATE_REPOSITORY=usuario/repositorio`.
abstract final class AppReleaseConfig {
  static const String repository = String.fromEnvironment(
    'UPDATE_REPOSITORY',
    defaultValue: 'maxupunk/Xmeye-pro',
  );

  /// Endpoint da API pública que devolve a última versão estável publicada
  /// (pré-lançamentos e rascunhos são ignorados pelo próprio GitHub).
  static Uri get latestReleaseApi =>
      Uri.https('api.github.com', '/repos/$repository/releases/latest');

  static Uri get releasesPage =>
      Uri.https('github.com', '/$repository/releases/latest');

  /// Nome do arquivo de hashes SHA-256 publicado junto com cada versão.
  static const String checksumsAssetName = 'checksums.txt';

  /// Marcadores nas notas da versão que tornam a atualização obrigatória.
  static const List<String> mandatoryMarkers = <String>[
    '[obrigatoria]',
    '[obrigatória]',
    '[mandatory]',
  ];

  /// Intervalo mínimo entre verificações automáticas em segundo plano.
  static const Duration autoCheckInterval = Duration(hours: 6);
}
