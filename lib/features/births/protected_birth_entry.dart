import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/api_client.dart';
import '../../offline_trust/offline_trust_frame.dart';
import '../../session/ranch_day.dart';
import '../../session/session_controller.dart';
import '../../session/session_navigation_coordinator.dart';
import '../../session/session_protection_ports.dart';
import '../../storage/local_store_controller.dart';
import '../../sync/sync_status_page.dart';
import '../../ui/status_views.dart';
import '../animals/animal_models.dart';
import '../pending_reviews/pending_review_scope.dart';
import '../producer/producer_field_tools.dart';
import 'birth_capture_page.dart';
import 'birth_context.dart';
import 'birth_draft.dart';
import 'birth_recovery.dart';
import 'birth_reservation.dart';
import 'birth_submission.dart';

/// Entry for a host that supplies its authorized mother and pregnancy catalog.
class ProtectedBirthEntry extends StatelessWidget {
  const ProtectedBirthEntry({
    super.key,
    required this.mothers,
    required this.pregnancies,
    required this.breeds,
    required this.colors,
    this.ranchToday,
  }) : animal = null;

  const ProtectedBirthEntry.forAnimal({super.key, required this.animal})
    : mothers = const [],
      pregnancies = const [],
      breeds = const {},
      colors = const {},
      ranchToday = null;

  final List<BirthMother> mothers;
  final List<BirthPregnancy> pregnancies;
  final Map<String, String> breeds;
  final Map<String, String> colors;
  final RanchToday? ranchToday;
  final AnimalRecord? animal;

  @override
  Widget build(BuildContext context) {
    final store = LocalStoreScope.maybeOf(context);
    if (store == null) return const SizedBox.shrink();
    final selectedAnimal = animal;
    final api = ProducerFieldToolsScope.clientOf(context);
    if (selectedAnimal != null &&
        (api == null ||
            selectedAnimal.sex != AnimalSex.female ||
            selectedAnimal.inventory != InventoryState.active)) {
      return const SizedBox.shrink();
    }
    final state = SessionScope.of(context).state;
    final ranchId = state is ActiveSession ? state.activeRanch?.id : null;
    if (state is! ActiveSession ||
        ranchId == null ||
        !(state.effectivePermissions.contains('birth.capture') ||
            selectedAnimal == null &&
                state.effectivePermissions.contains('reproduction.capture'))) {
      return const SizedBox.shrink();
    }
    final scope = (accountId: state.account.id, ranchId: ranchId);
    bool allows() =>
        store.store?.accountId == scope.accountId &&
        [OfflineCapability.consult, OfflineCapability.capture].every(
          (capability) => SessionNavigationScope.allows(context, (
            ranchId: ranchId,
            section: 'reproduction',
            capability: capability,
          )),
        );
    if (selectedAnimal != null) {
      return OutlinedButton.icon(
        onPressed: !allows()
            ? null
            : () {
                if (!allows()) return;
                unawaited(
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => _BirthPreparation(
                        api: api!,
                        mother: (
                          scope: scope,
                          id: selectedAnimal.id,
                          label: selectedAnimal.folio,
                        ),
                        sessionAtOpen: state,
                      ),
                    ),
                  ),
                );
              },
        icon: const Icon(Icons.add_circle_outline),
        label: const Text('Registrar parto'),
      );
    }
    return FilledButton(
      onPressed: !allows()
          ? null
          : () {
              if (!allows()) return;
              final storage = AccountBirthDraftStorage.protected(
                store,
                scope.accountId,
              );
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => BirthCapturePage(
                    scope: scope,
                    storage: storage,
                    mothers: mothers,
                    pregnancies: pregnancies,
                    breeds: breeds,
                    colors: colors,
                    ranchToday: ranchToday,
                  ),
                ),
              );
            },
      child: const Text('Borradores de parto'),
    );
  }
}

class _BirthPreparation extends StatefulWidget {
  const _BirthPreparation({
    required this.api,
    required this.mother,
    required this.sessionAtOpen,
  });

  final ApiClient api;
  final BirthMother mother;
  final ActiveSession sessionAtOpen;

  @override
  State<_BirthPreparation> createState() => _BirthPreparationState();
}

class _BirthPreparationState extends State<_BirthPreparation> {
  BirthContext? _data;
  MotherReservation? _reservation;
  final _reservationAccess = ValueNotifier(false);
  SessionController? _session;
  LocalStoreController? _store;
  AccountBirthDraftStorage? _draftStorage;
  bool _loading = true;

  BirthScope get scope => widget.mother.scope;

  bool _allows(String section, OfflineCapability cap) =>
      SessionNavigationScope.allows(context, (
        ranchId: scope.ranchId,
        section: section,
        capability: cap,
      ));

  bool _current() =>
      mounted &&
      identical(_session?.state, widget.sessionAtOpen) &&
      _store?.store?.accountId == scope.accountId &&
      _allows('reproduction', OfflineCapability.consult) &&
      _allows('reproduction', OfflineCapability.capture);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_session != null) return;
    _session = SessionScope.of(context);
    _store = LocalStoreScope.maybeOf(context);
    if (_store case final store?) {
      _draftStorage = AccountBirthDraftStorage.protected(
        store,
        scope.accountId,
      );
    }
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final client = await widget.api.forDelivery(_current);
    final data = client == null
        ? null
        : await loadBirthContext(client, widget.mother, _current);
    if (!mounted) return;
    if (_current() && client != null && data != null) {
      _reservation = MotherReservation(client);
      _reservationAccess.value = true;
      setState(() => _data = data);
    }
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _reservation?.dispose();
    _reservationAccess.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final trust = OfflineTrustScope.maybeOf(context);
    final sync = QueueSyncScope.maybeOf(context);
    if (data != null && _current() && trust != null) {
      return BirthCapturePage(
        scope: scope,
        storage: _draftStorage,
        mothers: [widget.mother],
        fixedMother: widget.mother,
        pregnancies: data.pregnancies,
        breeds: data.breeds,
        colors: data.colors,
        ranchToday: (_) => data.ranchDay,
        reservation: _reservation,
        reservationAccess: _reservationAccess,
        evidenceSource: _allows('birth_evidence', OfflineCapability.capture)
            ? PendingReviewScope.maybeOf(context)?.evidenceSource
            : null,
        onQueued: sync == null ? null : () => unawaited(sync.refresh()),
        submissionForDraft: (id) {
          final store = _store?.store;
          return store == null || !_current()
              ? null
              : BirthSubmission(
                  draftId: id,
                  store: store,
                  captureContext: () => trust.stampCapture().toContract(),
                  isCurrent: _current,
                );
        },
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Registrar parto')),
      body: _loading
          ? const LoadingView(label: 'Consultando los datos de la madre…')
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                StatusPanel(
                  kind: StatusKind.info,
                  title: 'No se pudo preparar el parto',
                  message:
                      'Revisa la conexión y vuelve a intentar. Si el aviso continúa, '
                      'pide al responsable que compruebe el acceso a la madre y los catálogos vigentes.',
                  actionLabel: 'Volver a intentar',
                  onAction: _load,
                ),
              ],
            ),
    );
  }
}
