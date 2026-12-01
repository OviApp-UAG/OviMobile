import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../session/session_protection_ports.dart';
import 'local_store.dart';
import 'local_store_failure.dart';

/// Estado del almacenamiento local de la cuenta en uso.
sealed class LocalStoreState {
  const LocalStoreState();
}

/// No hay acceso vigente: ningún almacenamiento expuesto.
final class LocalStoreClosed extends LocalStoreState {
  const LocalStoreClosed();
}

/// Abriendo el almacenamiento de [accountId].
final class LocalStoreOpening extends LocalStoreState {
  const LocalStoreOpening(this.accountId);

  final String accountId;
}

/// Almacenamiento de [accountId] listo para usarse.
final class LocalStoreReady extends LocalStoreState {
  const LocalStoreReady(this.store);

  /// Repositorios de esta cuenta y solo de ella.
  final LocalStore store;

  String get accountId => store.accountId;
}

/// No se pudo abrir el almacenamiento de [accountId]. Nada se borró.
final class LocalStoreFailed extends LocalStoreState {
  const LocalStoreFailed(this.accountId, this.failure);

  final String accountId;
  final LocalStoreFailure failure;
}

/// Expone una sola apertura vinculada al contexto de acceso vigente.
class LocalStoreController extends ChangeNotifier {
  LocalStoreController({
    required this._access,
    required this._openStore,
    this.onCaptured,
  }) {
    _access.localStoreAccessChanges.addListener(_syncAccess);
    _syncAccess();
  }

  final LocalStoreAccessSource _access;
  final LocalStoreOpenFn _openStore;
  final VoidCallback? onCaptured;

  LocalStoreState _state = const LocalStoreClosed();
  LocalStoreAccessContext? _target;
  int _generation = 0;
  Timer? _expiry;
  bool _notificationPending = false;

  /// Almacenamiento abierto que aún no se ha cerrado (el expuesto o el que
  /// está por exponerse).
  LocalStore? _open;
  CloseUncertain? _closeFailure;

  /// Cadena que serializa cierres y aperturas.
  Future<void> _work = Future<void>.value();

  bool _disposed = false;

  LocalStoreState get state {
    final target = _target;
    if (target == null || !_isCurrent(_generation, target)) {
      return const LocalStoreClosed();
    }
    final failure = _closeFailure;
    return failure == null
        ? _state
        : LocalStoreFailed(target.identity.accountId, failure);
  }

  /// Sticky for this controller. Recovery requires terminating the native
  /// process; the plugin cannot verify a failed close in place.
  CloseUncertain? get closeFailure => _closeFailure;

  /// Almacenamiento listo de la cuenta en sesión, o `null`.
  LocalStore? get store => switch (state) {
    LocalStoreReady(:final store) => store,
    _ => null,
  };

  LocalStore requireStore() {
    final current = state;
    if (current is LocalStoreReady) return current.store;
    if (current is LocalStoreFailed) throw current.failure;
    if (current is LocalStoreOpening) {
      throw StateError('El almacenamiento local aún se está abriendo.');
    }
    throw const LocalAccessDenied();
  }

  /// Se completa cuando terminan los cierres y aperturas en curso.
  Future<void> get idle => _work;

  bool _isCurrent(int generation, LocalStoreAccessContext target) =>
      !_disposed &&
      generation == _generation &&
      _access.localStoreAccess?.context == target;

  void _syncAccess() {
    if (_disposed) return;
    final decision = _access.localStoreAccess;
    _expiry?.cancel();
    if (decision != null) _expiry = Timer(decision.remaining, _syncAccess);
    final target = decision?.context;
    if (target == _target) return;
    _target = target;
    final generation = ++_generation;
    _setState(
      target == null
          ? const LocalStoreClosed()
          : LocalStoreOpening(target.identity.accountId),
    );
    _work = _work.then((_) => _transition(generation, target));
  }

  Future<void> _transition(
    int generation,
    LocalStoreAccessContext? target,
  ) async {
    await _closeOpen();
    if (_closeFailure != null ||
        target == null ||
        !_isCurrent(generation, target)) {
      return;
    }
    final account = target.identity.accountId;

    LocalStoreState next;
    try {
      final store = await _openStore(account);
      _open = store;
      if (!_isCurrent(generation, target)) {
        await _closeOpen();
        return;
      }
      store.bindAccess(
        target,
        () => _isCurrent(generation, target),
        (permission) => _access.allowsStorage(target, permission),
      );
      store.queue.onCaptured = onCaptured;
      next = LocalStoreReady(store);
    } on CloseUncertain catch (failure) {
      _rememberCloseFailure(failure);
      return;
    } on LocalAccessDenied {
      await _closeOpen();
      next = const LocalStoreClosed();
    } on LocalStoreFailure catch (failure) {
      await _closeOpen();
      next = LocalStoreFailed(account, failure);
    } catch (error) {
      await _closeOpen();
      next = LocalStoreFailed(account, OpenFailed(cause: error));
    }
    if (_isCurrent(generation, target)) {
      _setState(next);
    }
  }

  Future<void> _closeOpen() async {
    final store = _open;
    if (store == null || _closeFailure != null) return;
    try {
      await store.close();
      _open = null;
    } on CloseUncertain catch (failure) {
      _rememberCloseFailure(failure);
    }
  }

  void _rememberCloseFailure(CloseUncertain failure) {
    _closeFailure ??= failure;
    _setState(const LocalStoreClosed());
  }

  void _setState(LocalStoreState next) {
    _state = next;
    if (_disposed || _notificationPending) return;
    _notificationPending = true;
    // The navigation gate can invalidate access while its widgets build.
    scheduleMicrotask(() {
      _notificationPending = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _access.localStoreAccessChanges.removeListener(_syncAccess);
    _expiry?.cancel();
    _generation++;
    _work = _work.then((_) => _closeOpen());
    super.dispose();
  }
}

/// Expone el [LocalStoreController] a los widgets descendientes.
class LocalStoreScope extends InheritedNotifier<LocalStoreController> {
  const LocalStoreScope({
    super.key,
    required LocalStoreController controller,
    required super.child,
  }) : super(notifier: controller);

  static LocalStoreController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LocalStoreScope>();
    assert(scope != null, 'No hay un LocalStoreScope en el árbol.');
    return scope!.notifier!;
  }

  /// Igual que [of], pero sin fallar si no hay controlador en el árbol.
  static LocalStoreController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LocalStoreScope>()?.notifier;
}
