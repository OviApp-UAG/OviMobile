import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException;
import 'package:material_ui/material_ui.dart';

/// Tipo de aviso. El significado siempre se expresa con texto e icono,
/// nunca solo con color.
enum StatusKind { info, success, warning, error, empty }

/// Indicador de carga con etiqueta visible y accesible.
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      label: label,
      child: ExcludeSemantics(
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(width: 16),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    );
  }
}

/// Aviso con icono, título, qué hacer y una acción opcional.
///
/// Sirve para errores, estados vacíos, avisos y confirmaciones.
class StatusPanel extends StatelessWidget {
  const StatusPanel({
    super.key,
    required this.kind,
    required this.title,
    required this.message,
    this.supportReference,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.liveRegion = false,
  }) : assert(
         (actionLabel == null) == (onAction == null),
         'La acción necesita etiqueta y función.',
       );

  final StatusKind kind;
  final String title;
  final String message;

  /// Identificador para soporte, copiable por decisión de la persona.
  final String? supportReference;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  /// Anuncia el aviso a lectores de pantalla cuando aparece o cambia.
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (IconData icon, Color iconColor, String kindLabel) = switch (kind) {
      StatusKind.info => (Icons.info_outline, colors.primary, 'Información'),
      StatusKind.success => (
        Icons.check_circle_outline,
        colors.primary,
        'Correcto',
      ),
      StatusKind.warning => (
        Icons.warning_amber_outlined,
        colors.tertiary,
        'Aviso',
      ),
      StatusKind.error => (Icons.error_outline, colors.error, 'Error'),
      StatusKind.empty => (Icons.inbox_outlined, colors.primary, 'Sin datos'),
    };

    final reference = supportReference;
    final label = actionLabel;
    final background = switch (kind) {
      StatusKind.warning => colors.tertiaryContainer,
      StatusKind.error => colors.errorContainer,
      StatusKind.success => colors.primaryContainer,
      _ => colors.surface,
    };

    return Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: liveRegion,
      child: Material(
        color: background,
        shape: Border(
          left: BorderSide(color: iconColor, width: 3),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: iconColor,
                    semanticLabel: kindLabel,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: theme.textTheme.titleMedium),
                    ),
                  ),
                ],
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(message, style: theme.textTheme.bodyMedium),
              ],
              if (label != null) ...[
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: onAction,
                  icon: Icon(actionIcon ?? Icons.refresh),
                  label: Text(label),
                ),
              ],
              if (reference != null && reference.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.copy_outlined),
                  label: const Text('Copiar referencia para soporte'),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    try {
                      await Clipboard.setData(ClipboardData(text: reference));
                      if (!context.mounted) return;
                      messenger?.showSnackBar(
                        const SnackBar(content: Text('Referencia copiada.')),
                      );
                    } on PlatformException {
                      if (!context.mounted) return;
                      messenger?.showSnackBar(
                        const SnackBar(
                          content: Text('No se pudo copiar la referencia.'),
                        ),
                      );
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Acción de lista con toda la fila como objetivo táctil.
class FieldActionTile extends StatelessWidget {
  const FieldActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: ListTile(
        minTileHeight: 56,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: ExcludeSemantics(child: Icon(icon)),
        title: Text(label, style: theme.textTheme.titleMedium),
        subtitle: detail == null ? null : Text(detail!),
        trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
        onTap: onTap,
      ),
    );
  }
}

/// Encabezado de sección marcado para lectores de pantalla.
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key, this.large = false});

  final String text;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      header: true,
      child: Text(
        text,
        style: large ? textTheme.headlineSmall : textTheme.titleLarge,
      ),
    );
  }
}
