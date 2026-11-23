/// Aviso de un solo uso que confirma un cambio de rancho o un alta.
///
/// Elegir rancho o agregar el rancho recién creado cambia la sesión. Por la
/// regla de MOB-006, todo cambio de sesión bloquea la aplicación y reinicia
/// el navegador: la página que hizo el cambio y su `ScaffoldMessenger` se
/// destruyen. Por eso la confirmación no puede vivir en esa página: se
/// guarda aquí, fuera del `MaterialApp`, y la muestra el inicio después de
/// desbloquear.
///
/// Reglas:
/// - Se guarda a lo sumo un aviso, ligado a la cuenta y al rancho que
///   confirma.
/// - Nunca se entrega a otra cuenta. Si la sesión deja de ser de esa cuenta,
///   o el rancho activo deja de ser el que el aviso confirma, el aviso se
///   descarta: lo que dice ya no sería cierto.
/// - Se entrega una sola vez ([take]); quien lo recibe lo muestra hasta que
///   la persona lo descarta.
/// - Vive solo en memoria, lo que vive la aplicación abierta.
library;

import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import '../ui/status_views.dart';

/// Título de la advertencia de posible coincidencia con otro rancho.
const String coincidenceTitle = 'Hay otro rancho con datos parecidos';

/// Texto de la advertencia de coincidencia. No incluye ningún dato del otro
/// rancho (REGLAS_DE_NEGOCIO 2.4).
const String coincidenceMessage =
    'Ya existe otro rancho con la misma UPP o con nombre y ubicación '
    'parecidos. Tu rancho se creó de todos modos y los dos se mantienen '
    'separados: no se unen. Revisa que no lo hayas registrado antes. Si '
    'crees que es un error, avisa a soporte de OviApp.';

/// Etiqueta del botón que descarta el aviso.
const String ranchChangeNoticeDismissLabel = 'Entendido';

/// Confirmación de un cambio de rancho activo.
final class RanchChangeNotice {
  const RanchChangeNotice({
    required this.accountId,
    required this.ranchId,
    required this.title,
    required this.message,
    this.possibleCoincidence = false,
  });

  /// Cuenta que hizo el cambio. Solo a ella se le muestra.
  final String accountId;

  /// Rancho que queda activo con el cambio.
  final String ranchId;

  final String title;
  final String message;

  /// El alta vino con advertencia de posible coincidencia con otro rancho
  /// (REGLAS_DE_NEGOCIO 2.4). La advertencia no lleva datos del otro rancho.
  final bool possibleCoincidence;
}

/// Guarda el aviso pendiente de mostrar y lo descarta cuando deja de
/// corresponder a la sesión.
class RanchChangeNotices {
  RanchChangeNotices(this._session) {
    _session.addListener(_sessionChanged);
  }

  final SessionController _session;
  RanchChangeNotice? _pending;
  bool _disposed = false;

  /// Registra [notice] justo antes de aplicar el cambio que confirma.
  /// Sustituye cualquier aviso anterior.
  void post(RanchChangeNotice notice) {
    if (_disposed) {
      return;
    }
    _pending = notice;
  }

  /// Retira [notice] si sigue pendiente; por ejemplo, porque el cambio que
  /// confirmaba no se aplicó.
  void withdraw(RanchChangeNotice notice) {
    if (identical(_pending, notice)) {
      _pending = null;
    }
  }

  /// Entrega y consume el aviso de la sesión actual, si corresponde a su
  /// cuenta y a su rancho activo. No vuelve a entregarlo.
  RanchChangeNotice? take() {
    final notice = _pending;
    if (notice == null || !_matches(notice)) {
      return null;
    }
    _pending = null;
    return notice;
  }

  bool _matches(RanchChangeNotice notice) {
    final state = _session.state;
    return state is ActiveSession &&
        state.account.id == notice.accountId &&
        state.activeRanch?.id == notice.ranchId;
  }

  void _sessionChanged() {
    final notice = _pending;
    if (notice != null && !_matches(notice)) {
      _pending = null;
    }
  }

  void dispose() {
    _disposed = true;
    _pending = null;
    _session.removeListener(_sessionChanged);
  }
}

/// Expone [RanchChangeNotices] a los widgets descendientes.
class RanchChangeNoticesScope extends InheritedWidget {
  const RanchChangeNoticesScope({
    super.key,
    required this.notices,
    required super.child,
  });

  final RanchChangeNotices notices;

  /// Avisos, o `null` si no hay un ámbito en el árbol.
  static RanchChangeNotices? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RanchChangeNoticesScope>()?.notices;

  @override
  bool updateShouldNotify(RanchChangeNoticesScope oldWidget) =>
      notices != oldWidget.notices;
}

/// Muestra [notice] con su advertencia de coincidencia, si la trae. Se
/// anuncia a lectores de pantalla al aparecer y se descarta con
/// «Entendido».
class RanchChangeNoticePanel extends StatelessWidget {
  const RanchChangeNoticePanel({
    super.key,
    required this.notice,
    required this.onDismiss,
  });

  final RanchChangeNotice notice;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final coincidence = notice.possibleCoincidence;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatusPanel(
          kind: StatusKind.success,
          title: notice.title,
          message: notice.message,
          liveRegion: true,
          actionLabel: coincidence ? null : ranchChangeNoticeDismissLabel,
          actionIcon: Icons.check,
          onAction: coincidence ? null : onDismiss,
        ),
        if (coincidence) ...[
          const SizedBox(height: 8),
          StatusPanel(
            kind: StatusKind.warning,
            title: coincidenceTitle,
            message: coincidenceMessage,
            liveRegion: true,
            actionLabel: ranchChangeNoticeDismissLabel,
            actionIcon: Icons.check,
            onAction: onDismiss,
          ),
        ],
      ],
    );
  }
}
