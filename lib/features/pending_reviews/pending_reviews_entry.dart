import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../animals/animal_service.dart';
import 'pending_review_messages.dart';
import 'pending_review_models.dart';
import 'pending_review_scope.dart';
import 'pending_reviews_page.dart';

/// Entrada a «Pendientes del rancho» desde «Cuenta y rancho».
///
/// Aparece con un rancho activo, un servidor configurado y alguna de las
/// concesiones que la pantalla usa (`animals.view` para las fichas,
/// `corrections.review` para los posibles duplicados); el perfil no decide.
/// La página se abre en el navegador de la aplicación, dentro de la puerta
/// de protección de sesión (bloqueo local de ADR-004).
class PendingReviewsEntry extends StatefulWidget {
  const PendingReviewsEntry({super.key});

  @override
  State<PendingReviewsEntry> createState() => _PendingReviewsEntryState();
}

class _PendingReviewsEntryState extends State<PendingReviewsEntry> {
  /// Un doble toque abre una sola página.
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    final scope = PendingReviewScope.maybeOf(context);
    final service = scope?.service;
    if (session is! ActiveSession || scope == null || service == null) {
      return const SizedBox.shrink();
    }
    final membership = session.activeMembership;
    if (membership == null ||
        !(membership.permissions.contains(recordsViewPermission) ||
            membership.permissions.contains(duplicateReviewPermission))) {
      return const SizedBox.shrink();
    }
    final animalService = AnimalServiceScope.maybeOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: OutlinedButton.icon(
        onPressed: () async {
          if (_open) return;
          _open = true;
          try {
            await Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => PendingReviewsPage(
                  account: session.account,
                  membership: membership,
                  service: service,
                  operations: scope.operations,
                  evidenceSource: scope.evidenceSource,
                  imageProcessor: scope.imageProcessor,
                  animalService: animalService,
                ),
              ),
            );
          } finally {
            _open = false;
          }
        },
        icon: const Icon(Icons.pending_actions_outlined),
        label: const Text(pendingReviewsTitle),
      ),
    );
  }
}
