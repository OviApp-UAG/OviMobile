import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../session/offline_access_policy.dart';
import '../session/session_navigation_coordinator.dart';
import '../ui/status_views.dart';
import 'session_exit_controller.dart';
import 'session_exit_texts.dart';
import 'sign_out_page.dart';

/// Expone el [SessionExitController] a las pantallas.
class SessionExitScope extends InheritedNotifier<SessionExitController> {
  const SessionExitScope({
    super.key,
    required SessionExitController controller,
    required super.child,
  }) : super(notifier: controller);

  static SessionExitController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionExitScope>()?.notifier;

  static SessionExitController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'No hay un SessionExitScope en el árbol.');
    return controller!;
  }
}

/// Rodea lo que la aplicación muestra, con o sin sesión.
///
/// - **Sin sesión** pone encima de la pantalla de acceso el resultado del
///   último cierre y, si una cuenta dejó trabajo sin enviar, la advertencia
///   de no desinstalar. Sin nombres, ranchos ni conteos.
/// - **Con sesión y sin forma de entrar** (autorización offline vencida o no
///   verificable, o bloqueo local sin desbloqueo disponible) ofrece cerrar
///   sesión o cambiar de cuenta: de otro modo esa persona no podría dejar el
///   teléfono a otra cuenta (A-22). Mientras el desbloqueo local sí esté
///   disponible no se ofrece desde fuera: primero se desbloquea. La sesión
///   no dice si la autorización se está leyendo o falta: mientras se lee,
///   también cuenta como «sin forma de entrar».
/// - **Con sesión y con acceso** solo expone el controlador; la entrada está
///   en «Cuenta y rancho», dentro del área protegida.
class SessionExitFrame extends StatefulWidget {
  const SessionExitFrame({
    super.key,
    required this.controller,
    required this.navigation,
    required this.child,
  });

  final SessionExitController controller;
  final SessionNavigationCoordinator navigation;
  final Widget child;

  @override
  State<SessionExitFrame> createState() => _SessionExitFrameState();
}

class _SessionExitFrameState extends State<SessionExitFrame> {
  bool _confirming = false;
  bool _refreshPending = false;
  late Listenable _changes;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(SessionExitFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller ||
        widget.navigation != oldWidget.navigation) {
      _changes.removeListener(_refresh);
      _listen();
    }
  }

  void _listen() {
    _changes = Listenable.merge([
      widget.controller,
      widget.navigation,
      widget.navigation.protection,
    ]);
    _changes.addListener(_refresh);
  }

  /// La puerta de protección bloquea mientras se construye, y este marco es
  /// su ancestro: el redibujo se pide después, nunca durante la construcción.
  void _refresh() {
    if (_refreshPending) return;
    _refreshPending = true;
    scheduleMicrotask(() {
      _refreshPending = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _changes.removeListener(_refresh);
    super.dispose();
  }

  /// Hay sesión, pero la persona no puede llegar a «Cuenta y rancho».
  bool get _shutOut {
    final navigation = widget.navigation;
    // Una cuenta sin ranchos llega a «Cuenta y rancho» sin pasar por la
    // puerta (MOB-007): ahí ya tiene la entrada para cerrar sesión.
    if (!navigation.hasSession || navigation.isAccountOnly) return false;
    final identity = navigation.identity;
    final permission = navigation.shellPermission;
    if (identity == null || permission == null) return true;
    final status = navigation.policy
        .evaluate(
          metadata: navigation.metadata,
          identity: identity,
          permission: permission,
        )
        .status;
    if (status != OfflineAccessStatus.valid) return true;
    final protection = navigation.protection;
    return protection.isLocked && !protection.canUnlock;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final navigation = widget.navigation;
    final content = widget.child;
    return SessionExitScope(
      controller: controller,
      child: Builder(
        builder: (context) {
          final shutOut = _shutOut;
          // Al recuperar el acceso o al quedar sin sesión, la confirmación
          // abierta desde fuera ya no aplica.
          if (!shutOut) _confirming = false;
          final confirming = _confirming;
          final notices = navigation.hasSession
              ? const <Widget>[]
              : _notices(controller);
          final offerExit = shutOut && !confirming;
          final height = MediaQuery.sizeOf(context).height;
          return Column(
            children: [
              if (notices.isNotEmpty)
                Material(
                  child: SafeArea(
                    bottom: false,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: height * 0.45),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (index, notice) in notices.indexed) ...[
                              if (index != 0) const SizedBox(height: 8),
                              notice,
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              // Misma estructura en todos los casos: el contenido conserva
              // su estado cuando aparecen o desaparecen los avisos.
              Expanded(
                key: const ValueKey('session-exit-content'),
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: notices.isNotEmpty,
                  removeBottom: offerExit,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Offstage(offstage: confirming, child: content),
                      if (confirming)
                        SignOutPage(
                          onCancel: () => setState(() => _confirming = false),
                        ),
                    ],
                  ),
                ),
              ),
              if (offerExit)
                Material(
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() => _confirming = true),
                        icon: const Icon(Icons.logout),
                        label: const Text(signOutEntryLabel),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _notices(SessionExitController controller) {
    final outcome = controller.outcome;
    final work = controller.deviceWork;
    final settled = !controller.isClosing;
    return [
      if (outcome != null)
        StatusPanel(
          kind: outcome.work.isCertainlyEmpty && outcome.storageClosed
              ? StatusKind.info
              : StatusKind.warning,
          title: exitNoticeTitle,
          message: exitOutcomeMessage(outcome),
          liveRegion: true,
          actionLabel: settled ? exitNoticeDismissLabel : null,
          actionIcon: settled ? Icons.check : null,
          onAction: settled ? controller.acknowledgeOutcome : null,
        )
      else ...[
        if (work != null)
          StatusPanel(
            kind: StatusKind.warning,
            title: deviceWorkTitle(work),
            message: deviceWorkMessage(work),
          ),
        if (controller.pendingRemoteClosures > 0)
          StatusPanel(
            kind: StatusKind.info,
            title: pendingClosureTitle,
            message: pendingClosureText,
            actionLabel: pendingClosureRetryLabel,
            onAction: controller.flushPendingClosures,
          ),
      ],
    ];
  }
}
