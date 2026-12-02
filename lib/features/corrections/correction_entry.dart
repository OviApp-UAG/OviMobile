import 'package:material_ui/material_ui.dart';

import '../../api/connection_status.dart';
import '../../session/session_controller.dart';
import '../producer/producer_field_tools.dart';
import 'api_correction_service.dart';
import 'correction_models.dart';
import 'correction_pages.dart';

class CorrectionEntry extends StatelessWidget {
  const CorrectionEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final api = ProducerFieldToolsScope.clientOf(context);
    final session = SessionScope.of(context);
    final state = session.state;
    if (api == null ||
        state is! ActiveSession ||
        state.activeRanch == null ||
        !state.effectivePermissions.contains('correction.request')) {
      return const SizedBox.shrink();
    }
    final connection = ConnectionScope.of(context);
    return OutlinedButton.icon(
      onPressed: () async {
        if (!identical(session.state, state)) return;
        final identity = (
          accountId: state.account.id,
          ranchId: state.activeRanch!.id,
          affiliationId: null,
          session: state,
          generation: 0,
        );
        final authorization = ValueNotifier<CorrectionIdentity?>(identity);
        void invalidate() => authorization.value = null;
        final scope = CorrectionScope(authorization: authorization);
        final service = ApiCorrectionService(
          client: api,
          scope: scope,
          isOnline: () => connection.status is ConnectionAvailable,
          readCredentials: (expected) async {
            if (!identical(session.state, state)) return null;
            final token = await api.accessTokenProvider?.call();
            return token != null && identical(session.state, state)
                ? (identity: expected, token: token)
                : null;
          },
        );
        final route = MaterialPageRoute<void>(
          builder: (_) => CorrectionRequestsPage(service: service),
        );
        session.addListener(invalidate);
        try {
          await Navigator.of(context).push(route);
          await route.completed;
        } finally {
          session.removeListener(invalidate);
          scope.dispose();
          authorization.dispose();
        }
      },
      icon: const Icon(Icons.rule_outlined),
      label: const Text('Solicitudes de corrección'),
    );
  }
}
