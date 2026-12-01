import 'package:material_ui/material_ui.dart';

import '../../session/ranch_day.dart';
import '../../session/session_controller.dart';
import '../../session/session_navigation_coordinator.dart';
import '../../session/session_protection_ports.dart';
import '../../storage/local_store_controller.dart';
import 'birth_capture_page.dart';
import 'birth_draft.dart';
import 'birth_recovery.dart';

/// Entry for a host that supplies its authorized mother and pregnancy catalog.
class ProtectedBirthEntry extends StatelessWidget {
  const ProtectedBirthEntry({
    super.key,
    required this.mothers,
    required this.pregnancies,
    required this.breeds,
    required this.colors,
    this.ranchToday,
  });

  final List<BirthMother> mothers;
  final List<BirthPregnancy> pregnancies;
  final Map<String, String> breeds;
  final Map<String, String> colors;
  final RanchToday? ranchToday;

  @override
  Widget build(BuildContext context) {
    final store = LocalStoreScope.maybeOf(context);
    final state = SessionScope.of(context).state;
    final ranchId = state is ActiveSession ? state.activeRanch?.id : null;
    if (store == null ||
        state is! ActiveSession ||
        ranchId == null ||
        !(state.effectivePermissions.contains('birth.capture') ||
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
