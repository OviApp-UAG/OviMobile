import '../../storage/draft_repository.dart';
import '../../storage/local_store.dart';
import 'birth_draft.dart';

const _kind = 'birth-draft';

abstract interface class BirthDraftStorage {
  String get accountId;
  Future<List<Draft>> list(String ranchId);
  Future<void> save(Draft draft);
  Future<void> discard(String ranchId, String draftId);
}

/// Uses the encrypted database already opened for the acting account.
final class AccountBirthDraftStorage implements BirthDraftStorage {
  const AccountBirthDraftStorage(this._store);
  final LocalStore _store;

  @override
  String get accountId => _store.accountId;

  @override
  Future<List<Draft>> list(String ranchId) async =>
      (await _store.drafts.list(ranchId))
          .where((draft) => draft.kind == _kind)
          .toList();

  @override
  Future<void> save(Draft draft) => _store.drafts.save(draft);

  @override
  Future<void> discard(String ranchId, String draftId) async {
    final draft = await _store.drafts.find(ranchId, draftId);
    if (draft?.kind == _kind) await _store.drafts.delete(ranchId, draftId);
  }
}

Draft birthDraftRecord(String id, BirthDraft draft, String quantity) => Draft(
  draftId: id,
  ranchId: draft.scope.ranchId,
  kind: _kind,
  payload: {...draft.snapshot(), 'quantityInput': quantity},
);

/// Prevents concurrent editors in this app instance. Nothing here grants a
/// server lease or survives process death. A future API-023 adapter must
/// reacquire centrally and handle 10-second heartbeats and 30-second expiry.
final class LocalBirthLock {
  LocalBirthLock._(this._key);

  static final _held = <(String, bool, String)>{};

  final (String, bool, String) _key;
  bool _released = false;

  static LocalBirthLock? tryAcquire(
    String ranchId,
    String resourceId, {
    bool draft = false,
  }) {
    final key = (ranchId, draft, resourceId);
    return _held.add(key) ? LocalBirthLock._(key) : null;
  }

  void release() {
    if (_released) return;
    _released = true;
    _held.remove(_key);
  }
}
