import '../../storage/draft_repository.dart';
import '../../storage/local_store.dart';
import '../../storage/local_store_controller.dart';
import '../../storage/local_store_failure.dart';
import 'birth_draft.dart';

const _kind = 'BIRTH_CREATE';
bool _isBirth(Draft draft) =>
    (draft.kind == _kind || draft.kind == 'birth-draft') &&
    !draft.draftId.startsWith('birth-submit:');

abstract interface class BirthDraftStorage {
  String get accountId;
  Future<List<Draft>> list(String ranchId);
  Future<void> save(Draft draft);
  Future<void> discard(String ranchId, String draftId);
}

/// Uses the encrypted database already opened for the acting account.
final class AccountBirthDraftStorage implements BirthDraftStorage {
  AccountBirthDraftStorage(LocalStore store)
    : accountId = store.accountId,
      _readStore = (() => store);

  AccountBirthDraftStorage.protected(
    LocalStoreController controller,
    this.accountId,
  ) : _readStore = (() => controller.store);

  final LocalStore? Function() _readStore;

  @override
  final String accountId;

  LocalStore get _store {
    final store = _readStore();
    if (store == null || store.accountId != accountId) {
      throw const LocalAccessDenied();
    }
    return store;
  }

  @override
  Future<List<Draft>> list(String ranchId) async =>
      (await _store.drafts.list(ranchId)).where(_isBirth).toList();

  @override
  Future<void> save(Draft draft) async {
    if (draft.kind != _kind) throw const LocalAccessDenied();
    await _store.drafts.save(draft);
  }

  @override
  Future<void> discard(String ranchId, String draftId) async {
    final draft = await _store.drafts.find(ranchId, draftId);
    if (draft != null && _isBirth(draft)) {
      await _store.drafts.delete(ranchId, draftId);
    }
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
