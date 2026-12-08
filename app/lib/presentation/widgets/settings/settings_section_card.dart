import 'package:material_ui/material_ui.dart';

import '../../../core/theme/xmeye_theme.dart';

/// Card padrão das telas de configuração: ícone + título + divisor + conteúdo.
class SettingsSectionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? description;
  final List<Widget> children;
  final Color iconColor;
  final Widget? trailing;

  const SettingsSectionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
    this.description,
    this.iconColor = XmeyeColors.primary,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, color: iconColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const Divider(height: 24),
            if (description != null) ...<Widget>[
              Text(
                description!,
                style: const TextStyle(
                  color: XmeyeColors.textSecondary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
            ],
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Linha "rótulo …… valor" usada para exibir dados somente leitura.
class SettingsInfoRow extends StatelessWidget {
  final String label;
  final String value;

  const SettingsInfoRow(this.label, this.value, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: XmeyeColors.textSecondary),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: SelectableText(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
