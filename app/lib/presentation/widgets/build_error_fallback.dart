import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/xmeye_theme.dart';

/// Substitui a caixa cinza que o Flutter exibe em release quando um widget
/// falha ao montar: mostra o erro e oferece um caminho de volta, em vez de
/// deixar o usuário preso numa tela vazia.
abstract final class BuildErrorFallback {
  static void install() {
    final FlutterExceptionHandler? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      // Mantém o registro no console (inclusive em release).
      FlutterError.presentError(details);
      previous?.call(details);
    };

    // Em debug o Flutter já mostra a tela vermelha detalhada.
    if (kDebugMode) {
      return;
    }
    ErrorWidget.builder = (FlutterErrorDetails details) =>
        _BuildErrorView(message: details.exceptionAsString());
  }
}

class _BuildErrorView extends StatelessWidget {
  final String message;

  const _BuildErrorView({required this.message});

  @override
  Widget build(BuildContext context) {
    final NavigatorState? nav = Navigator.maybeOf(context);
    return Material(
      color: XmeyeColors.background,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.error_outline, size: 44, color: XmeyeColors.recordRed),
              const SizedBox(height: 12),
              const Text(
                'Não foi possível exibir esta tela',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: XmeyeColors.textSecondary),
              ),
              if (nav != null && nav.canPop()) ...<Widget>[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => nav.maybePop(),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Voltar'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
