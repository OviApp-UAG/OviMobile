import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';
import 'capture_time.dart';
import 'offline_trust_controller.dart';
import 'revocation_records.dart';

/// Expone el [OfflineTrustController] a las pantallas de captura.
class OfflineTrustScope extends InheritedNotifier<OfflineTrustController> {
  const OfflineTrustScope({
    super.key,
    required OfflineTrustController controller,
    required super.child,
  }) : super(notifier: controller);

  static OfflineTrustController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OfflineTrustScope>()?.notifier;

  static OfflineTrustController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'No hay un OfflineTrustScope en el árbol.');
    return controller!;
  }
}

/// Advertencia de reloj (reglas 4.3) para la persona.
String clockWarningMessage(CaptureTimeContext check) {
  final ahead = check.reasons.contains(TimeReviewReason.clockAhead);
  return 'La fecha y hora de este teléfono van '
      '${ahead ? 'adelantadas' : 'atrasadas'} respecto de la última '
      'referencia del servidor. Puedes seguir capturando: lo que guardes se '
      'conserva con la hora marcada como no verificable y el servidor decide '
      'si necesita revisión. La diferencia no cambia la fecha del corte. '
      'Corrige la fecha y hora en los ajustes del teléfono.';
}

/// Aviso de un bloqueo de la cuenta en este teléfono.
String accessHoldMessage(AccessHold hold) {
  const kept =
      'Lo que capturaste y aún no se envía sigue guardado y cifrado en este '
      'teléfono; no se borró y otra cuenta no puede verlo ni enviarlo.';
  return switch (hold.kind) {
    RevocationKind.accountSuspended =>
      'Tu cuenta fue suspendida por seguridad. $kept Comunícate con soporte '
          'de OviApp antes de que pueda entregarse.',
    RevocationKind.device =>
      'Este teléfono dejó de estar autorizado para tu cuenta. $kept Conéctate '
          'e inicia sesión con la misma cuenta para validar el acceso.',
    _ =>
      'La sesión de este teléfono fue cerrada desde el servidor. $kept Inicia '
          'sesión con la misma cuenta para entregarlo.',
  };
}

/// Aviso de ranchos retirados cuya cola anterior sigue sin acuse.
String pendingRevocationMessage(List<RevocationRecord> pending) {
  final ranches = pending.length == 1
      ? 'un rancho'
      : '${pending.length} ranchos';
  final counted = pending.every((record) => record.awaitingReceipt != null);
  final total = pending.fold<int>(
    0,
    (sum, record) => sum + (record.awaitingReceipt ?? 0),
  );
  final captures = !counted
      ? 'Lo que capturaste antes del retiro y aún no se envía'
      : total == 1
      ? 'Una captura anterior al retiro'
      : '$total capturas anteriores al retiro';
  final verb = counted && total == 1
      ? 'sigue guardada y cifrada'
      : counted
      ? 'siguen guardadas y cifradas'
      : 'sigue guardado y cifrado';
  return 'Se retiró tu acceso a $ranches. Sus datos ya no se muestran en '
      'este teléfono. $captures $verb aquí hasta que el servidor confirme '
      'que lo recibió; no se puede consultar ni editar.';
}

/// Aviso de ranchos retirados cuya cola anterior ya tiene acuse.
String settledRevocationMessage(List<RevocationRecord> settled) {
  final retained = settled.fold<int>(
    0,
    (sum, record) => sum + record.retainedOperations,
  );
  final kept = retained == 0
      ? ''
      : ' ${retained == 1 ? 'Una captura quedó' : '$retained capturas '
                      'quedaron'} en revisión del servidor; su copia sigue '
            'cifrada en este teléfono y no se puede consultar.';
  return 'El servidor confirmó que recibió lo que capturaste antes de que se '
      'retirara tu acceso. Ya no se muestran datos de ese rancho en este '
      'teléfono.$kept';
}

/// Muestra, encima del contenido, los avisos de reloj y de retiro de acceso.
///
/// Sin módulo activo entrega el contenido tal cual.
class OfflineTrustFrame extends StatelessWidget {
  const OfflineTrustFrame({
    super.key,
    required this.controller,
    required this.child,
  });

  final OfflineTrustController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!controller.isActive) {
      return OfflineTrustScope(controller: controller, child: child);
    }
    return OfflineTrustScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, content) {
          final notices = _notices();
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
              // Misma estructura con o sin avisos: el contenido conserva su
              // estado cuando aparecen o desaparecen.
              Expanded(
                key: const ValueKey('offline-trust-content'),
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: notices.isNotEmpty,
                  child: content!,
                ),
              ),
            ],
          );
        },
        child: child,
      ),
    );
  }

  List<Widget> _notices() {
    final check = controller.clockCheck;
    final hold = controller.hold;
    final pending = [
      for (final record in controller.records)
        if (record.stage == RevocationStage.pendingDelivery) record,
    ];
    final settled = [
      for (final record in controller.records)
        if (record.stage == RevocationStage.purged && !record.acknowledged)
          record,
    ];
    return [
      if (check != null && check.clockWarning)
        StatusPanel(
          kind: StatusKind.warning,
          title: 'Revisa la fecha y hora del teléfono',
          message: clockWarningMessage(check),
          liveRegion: true,
        ),
      if (hold != null)
        StatusPanel(
          kind: StatusKind.warning,
          title: hold.heldForSupport
              ? 'Cuenta suspendida'
              : 'Acceso retirado en este teléfono',
          message: accessHoldMessage(hold),
          liveRegion: true,
        ),
      if (pending.isNotEmpty)
        StatusPanel(
          kind: StatusKind.warning,
          title: 'Acceso a rancho retirado',
          message: pendingRevocationMessage(pending),
          liveRegion: true,
          actionLabel: controller.canDeliver ? 'Entregar ahora' : null,
          actionIcon: controller.canDeliver ? Icons.cloud_upload : null,
          onAction: controller.canDeliver ? controller.deliverPending : null,
        ),
      if (settled.isNotEmpty)
        StatusPanel(
          kind: StatusKind.info,
          title: 'Capturas anteriores recibidas',
          message: settledRevocationMessage(settled),
          actionLabel: 'Entendido',
          actionIcon: Icons.check,
          onAction: () {
            for (final record in settled) {
              controller.acknowledge(record.ranchId);
            }
          },
        ),
    ];
  }
}
