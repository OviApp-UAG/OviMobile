import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import 'local_store.dart';
import 'local_store_failure.dart';

/// Estado del almacenamiento local de la cuenta en uso.
sealed class LocalStoreState {
  const LocalStoreState();
}

/// No hay sesión: ningún almacenamiento abierto.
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

/// Mantiene abierto el almacenamiento de la cuenta en sesión y solo ese.
///
/// - Con sesión de la cuenta A abre el almacenamiento de A.
/// - Al cerrar sesión o cambiar a B deja de exponer el de A **en ese mismo
///   momento**, lo cierra y después abre el de B. Los datos de A quedan
///   cifrados en el archivo y reaparecen cuando A vuelve.
/// - Cambiar de rancho dentro de la misma cuenta no reabre nada.
/// - Si la cuenta cambia mientras una apertura está en curso, el resultado
///   de esa apertura se cierra y nunca se expone.
class LocalStoreController extends ChangeNotifier {
  LocalStoreController({required this._session, required this._openStore}) {
    _session.addListener(_onSessionChanged);
    _onSessionChanged();
  }

  final SessionController _session;
  final LocalStoreOpenFn _openStore;

  LocalStoreState _state = const LocalStoreClosed();

  /// Cuenta cuyo almacenamiento se quiere abierto (`null` sin sesión).
  String? _targetAccount;

  /// Aumenta con cada cambio de cuenta; invalida aperturas anteriores.
  int _generation = 0;

  /// Almacenamiento abierto que aún no se ha cerrado (el expuesto o el que
  /// está por exponerse).
  LocalStore? _open;

  /// Cadena que serializa cierres y aperturas.
  Future<void> _work = Future<void>.value();

  bool _disposed = false;

  LocalStoreState get state => _state;

  /// Almacenamiento listo de la cuenta en sesión, o `null`.
  LocalStore? get store => switch (_state) {
    LocalStoreReady(:final store) => store,
    _ => null,
  };

  /// Se completa cuando terminan los cierres y aperturas en curso.
  Future<void> get idle => _work;

  void _onSessionChanged() {
    final account = switch (_session.state) {
      ActiveSession(:final account) => account.id,
      NoSession() => null,
    };
    if (account == _targetAccount) {
      // Mismo usuario (por ejemplo, otro rancho): nada que hacer.
      return;
    }
    _targetAccount = account;
    final generation = ++_generation;

    // Deja de exponer el almacenamiento anterior de inmediato.
    _setState(
      account == null ? const LocalStoreClosed() : LocalStoreOpening(account),
    );
    _work = _work.then((_) => _transition(generation, account));
  }

  Future<void> _transition(int generation, String? account) async {
    await _closeOpen();
    if (account == null || generation != _generation || _disposed) {
      return;
    }

    LocalStoreState next;
    try {
      final store = await _openStore(account);
      if (generation != _generation || _disposed) {
        // La cuenta cambió mientras se abría: no se expone.
        await _safeClose(store);
        return;
      }
      _open = store;
      next = LocalStoreReady(store);
    } on LocalStoreFailure catch (failure) {
      next = LocalStoreFailed(account, failure);
    } catch (error) {
      next = LocalStoreFailed(account, OpenFailed(cause: error));
    }
    if (generation == _generation && !_disposed) {
      _setState(next);
    }
  }

  Future<void> _closeOpen() async {
    final store = _open;
    _open = null;
    if (store != null) {
      await _safeClose(store);
    }
  }

  static Future<void> _safeClose(LocalStore store) async {
    try {
      await store.close();
    } catch (_) {
      // Cerrar es la última acción con esa cuenta; un error aquí no debe
      // impedir abrir la siguiente.
    }
  }

  void _setState(LocalStoreState next) {
    _state = next;
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_onSessionChanged);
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
