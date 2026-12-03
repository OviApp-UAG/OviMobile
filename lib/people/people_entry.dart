/// Entrada a «Personas» desde «Cuenta y rancho».
library;

import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import '../ui/status_views.dart';
import 'pending_people_operations.dart';
import 'people_grants.dart';
import 'people_page.dart';

/// Etiqueta del botón que abre «Personas».
const String peopleEntryLabel = 'Personas e invitaciones';

/// Sección «Personas» de «Cuenta y rancho»: el mismo menú para toda cuenta
/// con sesión. Lo que cada quien puede hacer dentro depende de la concesión
/// que tenga en el rancho activo; ver y responder las invitaciones propias
/// no requiere ninguna, ni siquiera tener un rancho.
///
/// No se muestra sin sesión o sin servicio de personas (por ejemplo, sin
/// servidor configurado).
class PeopleEntry extends StatelessWidget {
  const PeopleEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final state = SessionScope.of(context).state;
    if (state is! ActiveSession ||
        PeopleServiceScope.maybeOf(context) == null) {
      return const SizedBox.shrink();
    }
    final canInvite = invitableProfiles(state.activeMembership).isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 28),
        const SectionHeading('Personas', large: true),
        const SizedBox(height: 4),
        Text(
          canInvite
              ? 'Invita personas al rancho activo, ajusta sus permisos y '
                    'revisa las invitaciones que te hayan hecho.'
              : 'Revisa las invitaciones que te hayan hecho y tu acceso en '
                    'el rancho activo.',
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(builder: (_) => const PeoplePage()),
          ),
          icon: const Icon(Icons.group_outlined),
          label: const Text(peopleEntryLabel),
        ),
      ],
    );
  }
}
