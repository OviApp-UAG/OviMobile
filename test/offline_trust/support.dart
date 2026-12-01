// Dobles y datos ficticios de las pruebas de MOB-021. Nada de esto se usa
// en lib/. Ninguna prueba lee el reloj real: el reloj de pared y el contador
// monotónico se inyectan.

import 'dart:async';

import 'package:ovimobile/offline_trust/boot_context.dart';
import 'package:ovimobile/offline_trust/restricted_queue.dart';
import 'package:ovimobile/offline_trust/revocation_records.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/operation_queue.dart';

const testDeviceId = '00000000-0000-4000-8000-00000000012d';

/// Referencia del servidor de las pruebas: 17 de noviembre de 2026, 15:00 UTC.
final serverReference = DateTime.utc(2026, 11, 17, 15);

/// «Teléfono» de prueba: contador desde el arranque y contador de arranques.
final class FakeBootClock implements MonotonicClock {
  FakeBootClock({this.elapsed = const Duration(hours: 1), this.bootCount = 7});

  /// Tiempo desde el arranque en curso. `null` simula un contador ilegible.
  Duration? elapsed;
  int bootCount;

  /// Continuidad fija, para simular un adaptador que no entrega un UUID.
  String? continuityOverride;

  String get bootContext =>
      continuityOverride ??
      bootContextId(deviceId: testDeviceId, bootCount: bootCount);

  void advance(Duration time) => elapsed = elapsed! + time;

  /// Reinicia el teléfono: arranque nuevo y contador desde cero.
  void reboot({Duration upFor = const Duration(minutes: 2)}) {
    bootCount++;
    elapsed = upFor;
  }

  @override
  MonotonicReading? read() {
    final value = elapsed;
    return value == null ? null : MonotonicReading(value, bootContext);
  }
}

/// Reloj de pared que la «persona» puede cambiar a mano.
final class FakeWallClock {
  FakeWallClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration time) => now = now.add(time);
}

OfflinePermission permissionFor(
  String ranchId, {
  String section = 'weights',
  OfflineCapability capability = OfflineCapability.consult,
}) => (ranchId: ranchId, section: section, capability: capability);

/// Autorización offline ficticia ligada a la lectura actual de [clock].
OfflineAuthorizationMetadata grantFor(
  OfflineIdentity identity,
  MonotonicClock clock, {
  String id = '00000000-0000-4000-8000-00000000012c',
  required Iterable<String> ranchIds,
  DateTime? reference,
  Duration validity = const Duration(days: 7),
  bool revoked = false,
}) {
  final at = reference ?? serverReference;
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: id,
      identity: identity,
      serverReferenceAt: at,
      expiresAt: at.add(validity),
      permissions: {
        for (final ranchId in ranchIds) ...[
          permissionFor(ranchId),
          permissionFor(ranchId, capability: OfflineCapability.capture),
        ],
      },
      revoked: revoked,
    ),
    referenceReading: clock.read()!,
  );
}

/// Registro de retiros en memoria. Puede simular fallos del almacén seguro.
final class MemoryRevocationStore implements RevocationRecordStore {
  final entries = <String, String>{};
  bool failReads = false;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> read(String accountId) async {
    if (failReads) throw StateError('almacén seguro de prueba no disponible');
    return entries[accountId];
  }

  @override
  Future<void> write(String accountId, String value) async {
    if (failWrites) throw StateError('almacén seguro de prueba no disponible');
    writes++;
    entries[accountId] = value;
  }
}

/// Entrega restringida simulada: el «servidor» responde con el estado que
/// [answer] indique para cada operación, o no responde si devuelve `null`.
final class FakeRestrictedDelivery implements RestrictedDeliveryPort {
  FakeRestrictedDelivery(this.answer);

  ReceiptStatus? Function(QueuedOperation operation) answer;
  final delivered = <({String accountId, String ranchId, int operations})>[];
  Object? failure;

  @override
  Future<void> deliver(RestrictedQueue queue) async {
    final pending = await queue.pending();
    delivered.add((
      accountId: queue.accountId,
      ranchId: queue.ranchId,
      operations: pending.length,
    ));
    if (failure case final Object error) throw error;
    for (final operation in pending) {
      // ADR-005: un acuse ya guardado no se vuelve a pedir ni a enviar.
      if (await queue.receipt(operation.operationId) != null) continue;
      final status = answer(operation);
      if (status == null) continue;
      await queue.recordReceipt(
        OperationReceipt(
          operationId: operation.operationId,
          status: status,
          receivedAt: DateTime.utc(2026, 11, 20, 18),
        ),
      );
    }
  }
}
