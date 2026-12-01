import 'dart:convert';

import 'local_store.dart';
import 'local_store_failure.dart';
import 'operation_queue.dart';
import 'storage_admission.dart';

typedef CaptureIntentReference = ({
  String ranchId,
  String kind,
  String intentId,
});

enum CaptureConfirmationStatus {
  pending,
  confirmed,
  conflict,
  denied,
  absent,
  uncertain,
  committedAccessRevoked,
  committedVerificationUnavailable,
  unavailable,
  inProgress,
}

final class CaptureConfirmation {
  const CaptureConfirmation._(this.status, [this.operationId]);

  final CaptureConfirmationStatus status;
  final String? operationId;
}

/// Coordinates one authorized opening from LocalStoreController. After it
/// drains and closes, construct a new coordinator over the replacement store,
/// using the persisted draft ID or a durably retained intent reference.
final class CaptureIntentCoordinator {
  CaptureIntentCoordinator(this._store);

  final LocalStore _store;
  OperationQueue get _queue => _store.queue;
  static final _activity = Expando<_CaptureActivity>();
  _CaptureActivity get _opening => _activity[_queue] ??= _CaptureActivity();

  /// Uses the persisted draft ID to recover registration even if its response
  /// was lost. The draft must already exist before its first registration.
  Future<CaptureIntentReference> registerDraft({
    required String ranchId,
    required String kind,
    required String draftId,
  }) async {
    final id = await _queue.registerIntent(ranchId, kind, draftId: draftId);
    return (ranchId: ranchId, kind: kind, intentId: id);
  }

  Future<CaptureConfirmation> recover(CaptureIntentReference intent) async {
    if (_opening.inProgress.contains(intent)) {
      return const CaptureConfirmation._(CaptureConfirmationStatus.inProgress);
    }
    final result = await _read(intent);
    return _resolveKnownOutcome(intent, result);
  }

  /// After safe reopening, only a successful, authorized read of the original
  /// durable PENDING row admits explicit confirmation. Promotion rechecks that
  /// row in the transaction that writes both the operation and its link.
  /// A missing row or a failed read never admits promotion.
  Future<CaptureConfirmation> confirm(
    CaptureIntentReference intent,
    OperationCapture capture,
  ) async {
    if (capture.ranchId != intent.ranchId || capture.kind != intent.kind) {
      return const CaptureConfirmation._(CaptureConfirmationStatus.denied);
    }
    if (!_opening.inProgress.add(intent)) {
      return const CaptureConfirmation._(CaptureConfirmationStatus.inProgress);
    }
    try {
      final frozen = _snapshot(capture);
      final prior = _resolveKnownOutcome(intent, await _read(intent, frozen));
      if (prior.status != CaptureConfirmationStatus.pending) return prior;

      try {
        final uuid = await _queue.promoteIntent(intent.intentId, frozen);
        _opening.committed[intent] = uuid;
        final visible = await _read(intent, frozen);
        if (visible.status == CaptureConfirmationStatus.denied) {
          return const CaptureConfirmation._(
            CaptureConfirmationStatus.committedAccessRevoked,
          );
        }
        return visible.operationId == uuid
            ? visible
            : const CaptureConfirmation._(
                CaptureConfirmationStatus.committedVerificationUnavailable,
              );
      } on LocalWriteConfirmationUnknown {
        _opening.uncertain.add(intent);
        return _resolveKnownOutcome(intent, await _read(intent, frozen));
      } on LocalWriteCommittedButAccessRevoked {
        _opening.committed[intent] = null;
        return const CaptureConfirmation._(
          CaptureConfirmationStatus.committedAccessRevoked,
        );
      } on CaptureIntentConflict {
        return const CaptureConfirmation._(CaptureConfirmationStatus.conflict);
      } on LocalRecordNotFound {
        return const CaptureConfirmation._(CaptureConfirmationStatus.absent);
      } on LocalAccessDenied {
        return const CaptureConfirmation._(CaptureConfirmationStatus.denied);
      } on Exception {
        return const CaptureConfirmation._(
          CaptureConfirmationStatus.unavailable,
        );
      }
    } finally {
      _opening.inProgress.remove(intent);
    }
  }

  CaptureConfirmation _resolveKnownOutcome(
    CaptureIntentReference intent,
    CaptureConfirmation result,
  ) {
    if (_opening.uncertain.contains(intent)) {
      if (result.status == CaptureConfirmationStatus.confirmed ||
          result.status == CaptureConfirmationStatus.conflict) {
        _opening.uncertain.remove(intent);
        _opening.committed[intent] = result.operationId;
      } else {
        return const CaptureConfirmation._(CaptureConfirmationStatus.uncertain);
      }
    }
    if (!_opening.committed.containsKey(intent)) return result;
    final expected = _opening.committed[intent];
    if (result.status == CaptureConfirmationStatus.denied ||
        result.status == CaptureConfirmationStatus.conflict ||
        (result.status == CaptureConfirmationStatus.confirmed &&
            (expected == null || expected == result.operationId))) {
      return result;
    }
    return const CaptureConfirmation._(
      CaptureConfirmationStatus.committedVerificationUnavailable,
    );
  }

  Future<CaptureConfirmation> _read(
    CaptureIntentReference intent, [
    OperationCapture? capture,
  ]) async {
    try {
      return await _store.runWithAccess(() async {
        final found = await _queue.findIntent(
          intent.ranchId,
          intent.kind,
          intent.intentId,
          matchingCapture: capture,
        );
        if (found == null) {
          return const CaptureConfirmation._(CaptureConfirmationStatus.absent);
        }
        final uuid = found.operationId;
        return uuid == null
            ? const CaptureConfirmation._(CaptureConfirmationStatus.pending)
            : CaptureConfirmation._(CaptureConfirmationStatus.confirmed, uuid);
      });
    } on CaptureIntentConflict {
      return const CaptureConfirmation._(CaptureConfirmationStatus.conflict);
    } on LocalAccessDenied {
      return const CaptureConfirmation._(CaptureConfirmationStatus.denied);
    } on Exception {
      return const CaptureConfirmation._(CaptureConfirmationStatus.unavailable);
    }
  }

  static OperationCapture _snapshot(OperationCapture capture) {
    Map<String, Object?> copy(Map<String, Object?> value) =>
        (jsonDecode(jsonEncode(value)) as Map<String, dynamic>);
    final context = capture.captureContext;
    return OperationCapture(
      ranchId: capture.ranchId,
      deviceId: capture.deviceId,
      kind: capture.kind,
      payload: copy(capture.payload),
      resourceId: capture.resourceId,
      baseVersion: capture.baseVersion,
      supersedesOperationId: capture.supersedesOperationId,
      effectiveDate: capture.effectiveDate,
      authorizationRef: capture.authorizationRef,
      captureContext: context == null ? null : copy(context),
      photos: List.unmodifiable(capture.photos),
    );
  }
}

final class _CaptureActivity {
  final inProgress = <CaptureIntentReference>{};
  final uncertain = <CaptureIntentReference>{};
  final committed = <CaptureIntentReference, String?>{};
}
