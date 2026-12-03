import 'package:material_ui/material_ui.dart';

/// Mantiene la acción de captura al alcance sin cubrir el formulario.
class FieldActionBar extends StatelessWidget {
  const FieldActionBar({super.key, required this.child, this.supporting});

  final Widget child;
  final Widget? supporting;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 10, 20, 12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  child,
                  if (supporting case final secondary?) ...[
                    const SizedBox(height: 4),
                    secondary,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
