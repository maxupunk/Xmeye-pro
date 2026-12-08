import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/config/app_release_config.dart';
import '../../../core/theme/xmeye_theme.dart';
import '../../../core/utils/result.dart';
import '../../../data/update/app_update_installer.dart';
import '../../../data/update/github_release_service.dart';
import '../../../data/update/update_preferences_store.dart';
import '../../../domain/entities/app_update_entity.dart';

/// Orquestra a verificação de novas versões e a exibição do diálogo.
class AppUpdateFlow {
  final GithubReleaseService releaseService;
  final AppUpdateInstaller installer;
  final UpdatePreferencesStore preferences;

  static bool _dialogOpen = false;

  AppUpdateFlow({
    GithubReleaseService? releaseService,
    AppUpdateInstaller? installer,
    UpdatePreferencesStore? preferences,
  })  : releaseService = releaseService ?? GithubReleaseService(),
        installer = installer ?? AppUpdateInstaller(),
        preferences = preferences ?? UpdatePreferencesStore();

  /// Verificação silenciosa ao abrir o app: respeita o intervalo mínimo e a
  /// versão pulada pelo usuário; falhas de rede não geram avisos.
  Future<void> checkOnStartup(BuildContext context) async {
    final DateTime now = DateTime.now();
    final DateTime? last = await preferences.lastCheck();
    if (last != null &&
        now.difference(last) < AppReleaseConfig.autoCheckInterval &&
        now.isAfter(last)) {
      return;
    }

    final Result<UpdateCheckOutcome> result = await releaseService.check();
    if (result case Success<UpdateCheckOutcome>(value: final UpdateCheckOutcome outcome)) {
      await preferences.markChecked(now);
      if (outcome is! UpdateAvailable) {
        return;
      }
      final String? skipped = await preferences.skippedVersion();
      if (!outcome.info.mandatory && skipped == outcome.info.version.toString()) {
        return;
      }
      if (context.mounted) {
        await _showDialog(context, outcome);
      }
    }
  }

  /// Verificação disparada pelo usuário: sempre informa o resultado.
  Future<void> checkManually(BuildContext context) async {
    final Result<UpdateCheckOutcome> result = await releaseService.check();
    if (!context.mounted) {
      return;
    }
    switch (result) {
      case Failure<UpdateCheckOutcome>(message: final String m):
        _snack(context, m, error: true);
      case Success<UpdateCheckOutcome>(value: final UpdateCheckOutcome outcome):
        await preferences.markChecked(DateTime.now());
        if (!context.mounted) {
          return;
        }
        switch (outcome) {
          case UpToDate(current: final AppVersion c):
            _snack(context, 'Você já está na versão mais recente ($c).');
          case UpdateAvailable():
            await preferences.setSkippedVersion(null);
            if (context.mounted) {
              await _showDialog(context, outcome);
            }
        }
    }
  }

  Future<void> _showDialog(BuildContext context, UpdateAvailable outcome) async {
    if (_dialogOpen) {
      return;
    }
    _dialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !outcome.info.mandatory,
        builder: (_) => AppUpdateDialog(
          outcome: outcome,
          flow: this,
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  static void _snack(BuildContext context, String msg, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.red.shade700 : XmeyeColors.primary,
        duration: const Duration(seconds: 3),
      ));
  }
}

enum _Stage { idle, downloading, installing, waitingPermission, failed }

/// Diálogo com notas da versão, progresso de download e ações.
class AppUpdateDialog extends StatefulWidget {
  final UpdateAvailable outcome;
  final AppUpdateFlow flow;

  const AppUpdateDialog({super.key, required this.outcome, required this.flow});

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  _Stage _stage = _Stage.idle;
  double? _progress;
  String? _error;
  File? _downloaded;
  UpdatePackage? _package;

  AppUpdateInfo get _info => widget.outcome.info;

  @override
  void initState() {
    super.initState();
    _package = widget.flow.installer.packageFor(_info);
  }

  bool get _busy =>
      _stage == _Stage.downloading || _stage == _Stage.installing;

  Future<void> _update() async {
    final UpdatePackage? pkg = _package;
    if (pkg == null) {
      await AppUpdateInstaller.openInBrowser(_info.pageUrl);
      return;
    }

    File? file = _downloaded;
    if (file == null || !file.existsSync()) {
      setState(() {
        _stage = _Stage.downloading;
        _progress = null;
        _error = null;
      });
      final Map<String, String> sums =
          await widget.flow.releaseService.fetchChecksums(_info);
      final bool hasChecksums = _info.assetNamed(
            AppReleaseConfig.checksumsAssetName,
          ) !=
          null;
      final String? expected = sums[pkg.asset.name];
      if (hasChecksums && expected == null) {
        _fail('Não foi possível obter o hash SHA-256 do pacote. '
            'Tente novamente mais tarde.');
        return;
      }
      final Result<File> res = await widget.flow.installer.download(
        pkg,
        expectedSha256: expected,
        onProgress: (int received, int total) {
          if (!mounted) {
            return;
          }
          setState(() => _progress = total > 0 ? received / total : null);
        },
      );
      if (!mounted) {
        return;
      }
      switch (res) {
        case Failure<File>(message: final String m):
          _fail(m);
          return;
        case Success<File>(value: final File f):
          file = f;
          _downloaded = f;
      }
    }

    setState(() => _stage = _Stage.installing);
    final Result<InstallOutcome> installed =
        await widget.flow.installer.install(file, pkg.kind);
    if (!mounted) {
      return;
    }
    switch (installed) {
      case Failure<InstallOutcome>(message: final String m):
        _fail(m);
      case Success<InstallOutcome>(value: InstallOutcome.permissionRequired):
        setState(() => _stage = _Stage.waitingPermission);
      case Success<InstallOutcome>(value: InstallOutcome.started):
        if (Platform.isAndroid) {
          // O instalador do sistema assume a partir daqui.
          setState(() => _stage = _Stage.idle);
          return;
        }
        // Desktop: o instalador substitui os arquivos após o app fechar.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        exit(0);
    }
  }

  void _fail(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _stage = _Stage.failed;
      _error = message;
    });
  }

  Future<void> _skip() async {
    await widget.flow.preferences
        .setSkippedVersion(_info.version.toString());
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool mandatory = _info.mandatory;
    return PopScope(
      canPop: !mandatory && !_busy,
      child: AlertDialog(
        title: Row(
          children: <Widget>[
            const Icon(Icons.system_update_rounded, color: XmeyeColors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                mandatory ? 'Atualização obrigatória' : 'Nova versão disponível',
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Versão ${_info.version} disponível '
                '(instalada: ${widget.outcome.current}).',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (mandatory) ...<Widget>[
                const SizedBox(height: 6),
                const Text(
                  'Esta versão contém correções necessárias para o '
                  'funcionamento do aplicativo.',
                  style: TextStyle(fontSize: 12.5, color: XmeyeColors.textSecondary),
                ),
              ],
              if (_info.releaseNotes.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                const Text('Novidades:', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: SingleChildScrollView(
                    child: Text(
                      _info.releaseNotes,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: XmeyeColors.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              ..._buildStatus(),
            ],
          ),
        ),
        actions: _buildActions(mandatory),
      ),
    );
  }

  List<Widget> _buildStatus() {
    switch (_stage) {
      case _Stage.downloading:
        final double? p = _progress;
        return <Widget>[
          LinearProgressIndicator(value: p),
          const SizedBox(height: 6),
          Text(
            p == null ? 'Baixando...' : 'Baixando... ${(p * 100).toStringAsFixed(0)}%',
            style: const TextStyle(fontSize: 12),
          ),
        ];
      case _Stage.installing:
        return const <Widget>[
          LinearProgressIndicator(),
          SizedBox(height: 6),
          Text(
            'Iniciando a instalação. O aplicativo será reiniciado.',
            style: TextStyle(fontSize: 12),
          ),
        ];
      case _Stage.waitingPermission:
        return const <Widget>[
          Text(
            'Permita que o XMEye Local Pro instale aplicativos na tela que foi '
            'aberta e depois toque em "Instalar" novamente.',
            style: TextStyle(fontSize: 12.5, color: XmeyeColors.textSecondary),
          ),
        ];
      case _Stage.failed:
        return <Widget>[
          Text(
            _error ?? 'Falha na atualização.',
            style: TextStyle(fontSize: 12.5, color: Colors.red.shade700),
          ),
        ];
      case _Stage.idle:
        if (_package == null) {
          return const <Widget>[
            Text(
              'Não há instalador automático para esta plataforma. '
              'A página de download será aberta.',
              style: TextStyle(fontSize: 12.5, color: XmeyeColors.textSecondary),
            ),
          ];
        }
        return const <Widget>[];
    }
  }

  List<Widget> _buildActions(bool mandatory) {
    final String primaryLabel = switch (_stage) {
      _ when _package == null => 'Abrir download',
      _Stage.failed => 'Tentar novamente',
      _Stage.waitingPermission => 'Instalar',
      _ => 'Atualizar agora',
    };
    return <Widget>[
      if (!mandatory && !_busy)
        TextButton(
          onPressed: _skip,
          child: const Text('Pular versão'),
        ),
      if (!mandatory && !_busy)
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Depois'),
        ),
      if (_stage == _Stage.failed)
        TextButton(
          onPressed: () => AppUpdateInstaller.openInBrowser(_info.pageUrl),
          child: const Text('Baixar manualmente'),
        ),
      FilledButton(
        onPressed: _busy ? null : _update,
        child: Text(primaryLabel),
      ),
    ];
  }
}
