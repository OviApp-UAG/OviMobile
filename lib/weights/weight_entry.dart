import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../api/api_result.dart';
import '../api/connection_status.dart';
import '../features/animals/animal_models.dart';
import '../features/producer/producer_field_tools.dart';
import '../offline_trust/offline_trust_frame.dart';
import '../session/session_controller.dart';
import '../session/session_navigation_coordinator.dart';
import '../session/session_protection_ports.dart';
import '../storage/local_store_controller.dart';
import '../storage/local_store_failure.dart';
import '../sync/sync_status_page.dart';
import 'weight_capture.dart';
import 'weight_page.dart';
import 'weight_rules.dart';

class WeightEntry extends StatelessWidget {
  const WeightEntry({super.key, required this.animal});

  final AnimalRecord animal;

  @override
  Widget build(BuildContext context) {
    final local = LocalStoreScope.maybeOf(context);
    final trust = OfflineTrustScope.maybeOf(context);
    if (local == null || trust == null || !trust.isActive) {
      return const SizedBox.shrink();
    }
    final session = SessionScope.of(context);
    final state = session.state;
    final ranchId = state is ActiveSession ? state.activeRanch?.id : null;
    if (state is! ActiveSession || ranchId == null) {
      return const SizedBox.shrink();
    }
    bool allows(OfflineCapability capability) => SessionNavigationScope.allows(
      context,
      (ranchId: ranchId, section: 'weights', capability: capability),
    );
    if (!allows(OfflineCapability.consult)) return const SizedBox.shrink();
    final api = ProducerFieldToolsScope.clientOf(context);
    final online = ConnectionScope.of(context).status is ConnectionAvailable;
    final account = state.account;
    final sync = QueueSyncScope.maybeOf(context);

    return OutlinedButton.icon(
      icon: const Icon(Icons.monitor_weight_outlined),
      label: const Text('Pesos y mediciones'),
      onPressed: local.store == null
          ? null
          : () async {
              final store = local.store;
              if (store == null ||
                  store.accountId != account.id ||
                  !allows(OfflineCapability.consult)) {
                return;
              }
              final access = store.accessContext;
              bool current() =>
                  context.mounted &&
                  identical(session.state, state) &&
                  identical(local.store, store) &&
                  store.accessContext == access &&
                  allows(OfflineCapability.consult);
              final records = <WeightRecord>[];
              try {
                for (final pending in await store.queue.pending(ranchId)) {
                  if (pending.kind != 'WEIGHT_CREATE' ||
                      pending.resourceId != animal.id) {
                    continue;
                  }
                  final date = DateTime.tryParse(pending.effectiveDate ?? '');
                  final kg = pending.payload['peso_kg'];
                  if (date != null && kg is num) {
                    records.add(
                      WeightRecord(
                        id: pending.operationId,
                        date: date,
                        kg: kg.toDouble(),
                        responsibleName:
                            pending.payload['responsable_id'] == account.id
                            ? account.name
                            : 'Responsable del registro',
                        pendingOnDevice: true,
                      ),
                    );
                  }
                }
              } on LocalAccessDenied {
                return;
              }
              if (online && api != null && current()) {
                ApiResult? reply;
                try {
                  final client = await api.forDelivery(current);
                  reply = await client?.get(
                    'ranches/$ranchId/animals/${animal.id}/weights/',
                  );
                } on http.ClientException {
                  // La consulta remota no impide consultar ni capturar localmente.
                }
                if (reply case ApiSuccess(data: final List rows)) {
                  for (final row in rows.whereType<Map<String, Object?>>()) {
                    final parsed = _serverWeight(row, account.name, account.id);
                    if (parsed != null) records.add(parsed);
                  }
                }
              }
              if (!context.mounted || !current()) return;
              final birth = animal.birthDate;
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => WeightPage(
                    animalId: animal.id,
                    folio: animal.folio,
                    records: records,
                    birthDate: birth == null
                        ? null
                        : DateTime(birth.year, birth.month, birth.day),
                    canCapture: allows(OfflineCapability.capture),
                    responsibles: [WeightResponsible(account.id, account.name)],
                    onSave: (draft) async {
                      if (access == null ||
                          !current() ||
                          !allows(OfflineCapability.capture)) {
                        throw const LocalAccessDenied();
                      }
                      final prepared = await store.queue.prepare(
                        buildWeightOperation(
                          draft,
                          ranchId: ranchId,
                          deviceId: access.identity.deviceId,
                          authorizationRef: access.authorizationId,
                          captureContext: trust
                              .stampCapture(monthlyCutoffApplies: false)
                              .toContract(),
                        ),
                      );
                      await store.queue.enqueue(prepared);
                      if (sync != null && current()) unawaited(sync.refresh());
                    },
                  ),
                ),
              );
            },
    );
  }
}

WeightRecord? _serverWeight(
  Map<String, Object?> row,
  String name,
  String accountId,
) {
  final date = DateTime.tryParse(row['fecha_efectiva']?.toString() ?? '');
  final id = row['id'];
  final kg = num.tryParse('${row['peso_kg']}');
  if (id is! String || date == null || kg == null || !kg.isFinite) return null;
  return WeightRecord(
    id: id,
    date: date,
    kg: kg.toDouble(),
    responsibleName: row['responsable_id'] == accountId
        ? name
        : 'Responsable del registro',
    milestone: WeightMilestone.values
        .where((m) => m.code == row['hito'])
        .firstOrNull,
  );
}
