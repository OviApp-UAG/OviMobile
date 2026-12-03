import '../../storage/capture_intent_coordinator.dart';
import '../../storage/draft_repository.dart';
import '../../storage/local_store.dart';
import '../../storage/local_store_failure.dart';
import '../../storage/operation_queue.dart';
import 'birth_draft.dart';

/// One durable draft identity supplied by the authorized capture route.
final class BirthSubmission {
  BirthSubmission({
    required this.draftId,
    required this.store,
    required this.captureContext,
    required this.isCurrent,
  }) : _coordinator = CaptureIntentCoordinator(store);

  final String draftId;
  final LocalStore store;
  final Map<String, Object?> Function() captureContext;
  final bool Function() isCurrent;
  final CaptureIntentCoordinator _coordinator;
  OperationCapture? _frozen;

  Future<CaptureConfirmation> confirm(
    BirthDraft draft,
    String? today,
    List<CapturePhoto> photos,
  ) async {
    final access = store.accessContext;
    if (!isCurrent() ||
        access == null ||
        access.identity.accountId != draft.scope.accountId ||
        access.permission.ranchId != draft.scope.ranchId) {
      throw const LocalAccessDenied();
    }
    final payload = draft.capturePayload(today);
    final capture = _frozen ??= OperationCapture(
      ranchId: draft.scope.ranchId,
      deviceId: access.identity.deviceId,
      kind: 'BIRTH_CREATE',
      resourceId: draft.mother!.id,
      effectiveDate: draft.date.trim(),
      authorizationRef: access.authorizationId,
      photos: List.unmodifiable(photos),
      payload: payload,
      captureContext: captureContext(),
    );
    // El editor conserva su propio borrador. La cola requiere guardar el
    // cuerpo exacto del envío antes de promover su intención.
    final pendingId = 'birth-submit:$draftId';
    final existing = await store.drafts.find(draft.scope.ranchId, pendingId);
    if (!isCurrent()) throw const LocalAccessDenied();
    if (existing != null) {
      final intent = await _coordinator.registerDraft(
        ranchId: capture.ranchId,
        kind: capture.kind,
        draftId: pendingId,
      );
      final recovered = await _coordinator.recover(intent);
      if (recovered.status != CaptureConfirmationStatus.pending) {
        if (recovered.operationId case final id?) {
          if (!await store.queue.matchesSubmittedBirth(id, capture)) {
            throw const CaptureIntentConflict();
          }
        }
        return recovered;
      }
    }
    await store.drafts.save(
      Draft(
        draftId: pendingId,
        ranchId: capture.ranchId,
        kind: capture.kind,
        payload: capture.payload,
      ),
    );
    if (!isCurrent()) throw const LocalAccessDenied();
    final intent = await _coordinator.registerDraft(
      ranchId: capture.ranchId,
      kind: capture.kind,
      draftId: pendingId,
    );
    if (!isCurrent()) throw const LocalAccessDenied();
    return _coordinator.confirm(intent, capture);
  }
}
