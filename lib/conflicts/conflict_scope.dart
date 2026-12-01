import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';
import 'conflict_center.dart';
import 'conflicts_page.dart';

/// Expone el [ConflictCenter] a las pantallas. Vive por encima del
/// navegador porque todo cambio de sesión lo reinicia (MOB-006).
class ConflictScope extends InheritedNotifier<ConflictCenter> {
  const ConflictScope({
    super.key,
    required ConflictCenter center,
    required super.child,
  }) : super(notifier: center);

  /// Centro de conflictos, o `null` si la aplicación se montó sin él.
  static ConflictCenter? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConflictScope>()?.notifier;
}

/// Título de la sección en «Cuenta y rancho».
const String conflictsEntryTitle = 'Conflictos y rechazos';

/// Etiqueta del botón que abre la lista.
const String conflictsEntryAction = 'Ver conflictos y rechazos';

/// Entrada a la lista de conflictos del rancho activo.
///
/// No se muestra sin acceso a las capturas del teléfono (sin rancho activo,
/// sin autorización para trabajar sin conexión o con la app bloqueada): no
/// hay nada de ese rancho que enseñar.
class ConflictsEntry extends StatefulWidget {
  const ConflictsEntry({super.key});

  @override
  State<ConflictsEntry> createState() => _ConflictsEntryState();
}

class _ConflictsEntryState extends State<ConflictsEntry> {
  bool _requested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_requested) return;
    _requested = true;
    // La cola no avisa cuando la sincronización guarda un acuse: el conteo
    // se vuelve a leer cada vez que se abre «Cuenta y rancho». Fuera de la
    // construcción, porque la lectura notifica.
    final center = ConflictScope.maybeOf(context);
    if (center != null) Future<void>.microtask(center.refresh);
  }

  @override
  Widget build(BuildContext context) {
    final center = ConflictScope.maybeOf(context);
    if (center == null) return const SizedBox.shrink();
    final snapshot = center.snapshot;
    if (snapshot.phase == ConflictPhase.closed) return const SizedBox.shrink();

    final pending = snapshot.needingAttention;
    final summary = switch (snapshot.phase) {
      ConflictPhase.loading => 'Revisando las capturas de este rancho…',
      ConflictPhase.failed =>
        'No se pudieron revisar las capturas de este rancho.',
      _ => switch (pending) {
        0 => 'Ninguna captura de este rancho pide tu atención.',
        1 => 'Una captura de este rancho pide tu atención.',
        _ => '$pending capturas de este rancho piden tu atención.',
      },
    };
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeading(conflictsEntryTitle),
          const SizedBox(height: 8),
          Text(summary, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const ConflictsPage()),
            ),
            icon: const Icon(Icons.rule_outlined),
            label: const Text(conflictsEntryAction),
          ),
        ],
      ),
    );
  }
}
