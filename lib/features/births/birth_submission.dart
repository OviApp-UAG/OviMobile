import '../../session/session_protection_ports.dart';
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
    required this.grant,
    required this.clock,
  }) : _coordinator = CaptureIntentCoordinator(store);

  final String draftId;
  final LocalStore store;
  final OfflineAuthorizationMetadata grant;
  final MonotonicClock clock;
  final CaptureIntentCoordinator _coordinator;
  OperationCapture? _frozen;

  Future<CaptureConfirmation> confirm(
    BirthDraft draft,
    String? today,
    List<CapturePhoto> photos,
  ) async {
    final access = store.accessContext;
    if (access == null ||
        access.identity.accountId != draft.scope.accountId ||
        access.permission.ranchId != draft.scope.ranchId ||
        access.identity != grant.authorization.identity ||
        access.authorizationId != grant.authorization.id) {
      throw const LocalAccessDenied();
    }
    final payload = draft.capturePayload(today);
    final continuity = grant.referenceReading.continuityId;
    final hasBootId = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      caseSensitive: false,
    ).hasMatch(continuity);
    final elapsed = hasBootId
        ? clock.read()?.since(grant.referenceReading)
        : null;
    final capture = _frozen ??= OperationCapture(
      ranchId: draft.scope.ranchId,
      deviceId: access.identity.deviceId,
      kind: 'BIRTH_CREATE',
      resourceId: draft.mother!.id,
      effectiveDate: draft.date.trim(),
      authorizationRef: access.authorizationId,
      photos: List.unmodifiable(photos),
      payload: payload,
      captureContext: {
        'declared_at': DateTime.now().toUtc().toIso8601String(),
        'server_reference_at': grant.authorization.serverReferenceAt
            .toUtc()
            .toIso8601String(),
        'monotonic_elapsed_ms': elapsed?.inMilliseconds,
        'boot_context_id': elapsed == null
            ? null
            : grant.referenceReading.continuityId,
        'time_confidence': elapsed == null ? 'UNCERTAIN' : 'CONTRASTABLE',
      },
    );
    final existing = await store.drafts.find(draft.scope.ranchId, draftId);
    if (existing != null) {
      final intent = await _coordinator.registerDraft(
        ranchId: capture.ranchId,
        kind: capture.kind,
        draftId: draftId,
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
        draftId: draftId,
        ranchId: capture.ranchId,
        kind: capture.kind,
        payload: capture.payload,
      ),
    );
    final intent = await _coordinator.registerDraft(
      ranchId: capture.ranchId,
      kind: capture.kind,
      draftId: draftId,
    );
    return _coordinator.confirm(intent, capture);
  }
}
