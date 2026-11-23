import 'package:material_ui/material_ui.dart';

import 'session_models.dart';

/// Contexto de sesión visible en la aplicación.
sealed class SessionState {
  const SessionState();
}

/// No hay cuenta en uso. Es el estado inicial de la aplicación.
final class NoSession extends SessionState {
  const NoSession();
}

/// Hay una cuenta en uso, con sus vínculos activos y, quizá, un rancho activo.
final class ActiveSession extends SessionState {
  ActiveSession._({
    required this.account,
    required List<RanchMembership> memberships,
    required this.activeMembership,
  }) : memberships = List.unmodifiable(memberships);

  final Account account;

  /// Vínculos activos de la cuenta, en el orden recibido.
  final List<RanchMembership> memberships;

  /// Vínculo del rancho activo, o `null` si todavía no se eligió.
  final RanchMembership? activeMembership;

  Ranch? get activeRanch => activeMembership?.ranch;

  /// Permisos efectivos: siempre los del vínculo activo y solo esos.
  Set<String> get effectivePermissions =>
      activeMembership?.permissions ?? const <String>{};
}

/// Administra el contexto de cuenta y rancho activo.
///
/// Reglas (REGLAS_DE_NEGOCIO 2.1 y ADR-004): cada rancho es un ámbito
/// separado; al cambiar de rancho los permisos se recalculan con el vínculo
/// nuevo y nunca se arrastran los del anterior.
class SessionController extends ChangeNotifier {
  SessionController();

  SessionState _state = const NoSession();

  SessionState get state => _state;

  /// Establece la cuenta y sus vínculos.
  ///
  /// Solo se conservan los vínculos activos (uno por rancho). Si
  /// [activeRanchId] corresponde a uno de ellos, ese rancho queda activo; si
  /// la cuenta tiene un único vínculo activo, se activa ese; en otro caso no
  /// hay rancho activo hasta que la persona elija uno.
  void establish({
    required Account account,
    required Iterable<RanchMembership> memberships,
    String? activeRanchId,
  }) {
    final seen = <String>{};
    final active = [
      for (final membership in memberships)
        if (membership.isActive && seen.add(membership.ranch.id)) membership,
    ];

    RanchMembership? selected;
    if (activeRanchId != null) {
      selected = _find(active, activeRanchId);
    } else if (active.length == 1) {
      selected = active.single;
    }

    _state = ActiveSession._(
      account: account,
      memberships: active,
      activeMembership: selected,
    );
    notifyListeners();
  }

  /// Activa el rancho [ranchId] si pertenece a los vínculos de la cuenta.
  ///
  /// Devuelve `false` y no cambia nada si no hay sesión o si el rancho no es
  /// de la cuenta.
  bool selectRanch(String ranchId) {
    final current = _state;
    if (current is! ActiveSession) {
      return false;
    }
    final membership = _find(current.memberships, ranchId);
    if (membership == null) {
      return false;
    }
    if (identical(membership, current.activeMembership)) {
      return true;
    }
    _state = ActiveSession._(
      account: current.account,
      memberships: current.memberships,
      activeMembership: membership,
    );
    notifyListeners();
    return true;
  }

  /// Incorpora a la sesión en curso el vínculo de un rancho recién creado.
  ///
  /// [accountId] es la cuenta que creó el rancho. Devuelve `false` y no
  /// cambia nada si no hay sesión, si la cuenta en sesión ya no es
  /// [accountId] (cambió mientras se creaba), si el vínculo no está activo o
  /// si la cuenta ya tiene un vínculo con ese rancho (no se duplica ni se
  /// sustituye). Con [activate] el rancho nuevo queda activo y los permisos
  /// efectivos pasan a ser solo los de [membership]; sin él, el rancho
  /// activo no cambia. Notifica una sola vez.
  bool addMembership(
    RanchMembership membership, {
    required String accountId,
    bool activate = false,
  }) {
    final current = _state;
    if (current is! ActiveSession ||
        current.account.id != accountId ||
        !membership.isActive ||
        _find(current.memberships, membership.ranch.id) != null) {
      return false;
    }
    _state = ActiveSession._(
      account: current.account,
      memberships: [...current.memberships, membership],
      activeMembership: activate ? membership : current.activeMembership,
    );
    notifyListeners();
    return true;
  }

  /// Quita la cuenta y el rancho activo de la aplicación.
  void clear() {
    if (_state is NoSession) {
      return;
    }
    _state = const NoSession();
    notifyListeners();
  }

  static RanchMembership? _find(
    List<RanchMembership> memberships,
    String ranchId,
  ) {
    for (final membership in memberships) {
      if (membership.ranch.id == ranchId) {
        return membership;
      }
    }
    return null;
  }
}

/// Expone el [SessionController] a los widgets descendientes.
class SessionScope extends InheritedNotifier<SessionController> {
  const SessionScope({
    super.key,
    required SessionController controller,
    required super.child,
  }) : super(notifier: controller);

  static SessionController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SessionScope>();
    assert(scope != null, 'No hay un SessionScope en el árbol.');
    return scope!.notifier!;
  }
}
