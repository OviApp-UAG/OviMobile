import 'package:sqflite_sqlcipher/sqlite_api.dart';

import '../session/session_protection_ports.dart';

typedef StorageAdmission = Future<T> Function<T>(
  String ranchId,
  OfflineCapability? capability,
  Future<T> Function(bool Function(String section) allows) work, {
  StorageWrite? write,
  QueueMaintenanceAction? maintenance,
});

enum QueueMaintenanceAction { recordReceipt, purgeConfirmed }

/// Reserved for a trusted synchronization adapter. No production adapter
/// exists until ADR-005 can verify the session and the scope of delivery.
/// The caller must already have verified the server receipt before recording it.
typedef QueueMaintenanceAuthorizer = bool Function(
  QueueMaintenanceAction action,
  LocalStoreAccessContext context,
  String section,
);

sealed class LocalWriteDeliveryFailure implements Exception {
  const LocalWriteDeliveryFailure();
}

/// SQLite acknowledged the commit, but access changed before delivery.
final class LocalWriteCommittedButAccessRevoked
    extends LocalWriteDeliveryFailure {
  const LocalWriteCommittedButAccessRevoked();
}

/// The callback finished, but SQLite did not acknowledge the commit.
/// Reconcile by the original draft or operation ID after restoring authorization.
final class LocalWriteConfirmationUnknown extends LocalWriteDeliveryFailure {
  const LocalWriteConfirmationUnknown();
}

/// Tracks the outcome of a single transaction that may change stored data.
final class StorageWrite {
  bool _committed = false;
  bool get committed => _committed;

  Future<bool> transaction(
    Database database,
    Future<bool> Function(Transaction) work,
  ) async {
    var changed = false;
    try {
      final result = await database.transaction((txn) async {
        changed = await work(txn);
        return changed;
      });
      _committed = result;
      return result;
    } catch (_) {
      if (changed) throw const LocalWriteConfirmationUnknown();
      rethrow;
    }
  }
}
