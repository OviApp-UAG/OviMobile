/// Textos del cierre de sesión, en español de México.
///
/// Ninguno nombra a la cuenta, al rancho ni un folio: lo que se muestra
/// después de cerrar lo puede leer la siguiente persona que tome el teléfono.
library;

import 'session_exit_controller.dart';
import 'session_exit_ports.dart';
import 'session_exit_records.dart';

/// Entrada en «Cuenta y rancho» y en las pantallas sin acceso.
const String signOutEntryLabel = 'Cerrar sesión o cambiar de cuenta';

const String signOutTitle = 'Cerrar sesión';
const String signOutConfirmLabel = 'Cerrar sesión';
const String signOutCancelLabel = 'Seguir en mi cuenta';
const String signOutProgressLabel = 'Cerrando sesión';
const String signOutCountingLabel = 'Contando lo que falta por enviar';

const String signOutPendingHeading = 'Lo que tu cuenta tiene en este teléfono';

/// Reglas de negocio 2.5 y 4.3: se conserva, cifrado y ligado a la cuenta.
const String signOutKeptText =
    'Cerrar sesión no borra capturas ni borradores: se quedan cifrados en '
    'este teléfono, ligados a tu cuenta. Otra cuenta que entre aquí no puede '
    'verlos ni enviarlos. Para enviarlos, vuelve a entrar con esta misma '
    'cuenta.';

const String lossWarningTitle =
    'Lo que no se ha enviado solo existe en este teléfono';

/// Reglas de negocio 2.5, 4.3 y 10.3: sin copia, la pérdida es definitiva y
/// reinstalar no renueva la vigencia.
const String lossWarningText =
    'No hay copia de respaldo. Si desinstalas OviApp, borras sus datos, '
    'restableces el teléfono o lo pierdes, lo que no se haya enviado se '
    'pierde. Reinstalar OviApp no lo recupera ni renueva los 7 días de uso '
    'sin conexión: para volver a trabajar tendrás que conectarte e iniciar '
    'sesión.';

const String consultCopyHeading = 'Copias de consulta descargadas';

/// Reglas de negocio 4.2: retirar una copia sincronizada no es destruir
/// trabajo sin enviar.
const String consultCopyText =
    'Retirar una copia de consulta es otra acción: solo quita de este '
    'teléfono datos que ya están en el servidor. Nunca incluye capturas sin '
    'enviar ni borradores, y cerrar sesión no la retira.';

const String consultCopyUnavailableText =
    'Ahora no hay ninguna que se pueda retirar desde aquí.';

const String consultCopyRemoveLabel =
    'Retirar la copia de consulta del rancho activo';

const String consultCopyConfirmText =
    'Se quitará de este teléfono la copia de consulta del rancho activo. No '
    'se borra nada en el servidor ni lo que falta por enviar.';

const String consultCopyConfirmLabel = 'Retirar copia';
const String consultCopyKeepLabel = 'Conservarla';

String consultCopyResultText(int? removed) => switch (removed) {
  null => 'No se pudo retirar la copia de consulta. No se quitó nada.',
  0 => 'No había copia de consulta que retirar.',
  _ =>
    'Se retiró la copia de consulta. Lo que falta por enviar y tus '
        'borradores siguen intactos.',
};

String _counted(int count, String one, String many) =>
    count == 1 ? '1 $one' : '$count $many';

String _joined(List<String> parts) => switch (parts.length) {
  1 => parts.single,
  _ => '${parts.sublist(0, parts.length - 1).join(', ')} y ${parts.last}',
};

/// Cuántos pendientes hay (reglas de negocio 2.5), sin contenido.
String pendingWorkSummary(PendingWork work) {
  if (work.total == 0) {
    return work.complete
        ? 'No tiene capturas ni borradores pendientes.'
        : 'No se pudo contar lo que tu cuenta tiene guardado sin enviar. Si '
              'tenías capturas o borradores, siguen guardados.';
  }
  final parts = [
    if (work.unsent > 0)
      _counted(work.unsent, 'captura sin enviar', 'capturas sin enviar'),
    if (work.open > 0)
      _counted(
        work.open,
        'captura que el servidor ya recibió y sigue abierta',
        'capturas que el servidor ya recibió y siguen abiertas',
      ),
    if (work.drafts > 0) _counted(work.drafts, 'borrador', 'borradores'),
  ];
  final more = work.complete
      ? ''
      : ' Puede haber más: solo se pudo contar lo del rancho activo que tu '
            'acceso vigente deja consultar.';
  return 'Tiene ${_joined(parts)}.$more';
}

const String exitNoticeTitle = 'Sesión cerrada en este teléfono';
const String exitNoticeDismissLabel = 'Entendido';

const String _keepInstalled =
    'No desinstales OviApp ni borres sus datos: se perdería.';

/// Qué pasó al cerrar: con lo guardado, con el servidor y con la base.
String exitOutcomeMessage(ExitOutcome outcome) {
  final kept = outcome.work.isCertainlyEmpty
      ? 'No quedaban capturas ni borradores pendientes.'
      : 'Lo que no se había enviado sigue guardado y cifrado aquí, ligado a '
            'la cuenta que cerró sesión; otra cuenta no puede verlo ni '
            'enviarlo. $_keepInstalled';
  final remote = switch (outcome.remote) {
    RemoteExit.notNeeded =>
      'Este teléfono no tenía una sesión del servidor que cerrar.',
    RemoteExit.inProgress => 'Confirmando el cierre con el servidor…',
    RemoteExit.confirmed => 'El servidor confirmó el cierre.',
    RemoteExit.notRecognized =>
      'El servidor ya no reconocía esta sesión: no se puede usar para entrar.',
    // ADR-004: se informa que no se confirmó y que se completará.
    RemoteExit.deferred =>
      'No se pudo confirmar el cierre en el servidor. Se completará cuando '
          'haya conexión; este teléfono ya no tiene acceso.',
    RemoteExit.refused =>
      'El servidor no aceptó el cierre de esta sesión y no se volverá a '
          'intentar. Este teléfono ya no tiene acceso.',
    RemoteExit.credentialsRetained =>
      'No se pudieron retirar del teléfono las credenciales de esta sesión. '
          'OviApp lo intentará de nuevo al abrirse o al recuperar conexión.',
  };
  final storage = outcome.storageClosed
      ? ''
      : ' No se pudo confirmar que lo guardado quedara cerrado. Reinicia el '
            'teléfono antes de que otra persona use OviApp.';
  return '$kept $remote$storage';
}

String deviceWorkTitle(RetainedWork work) => switch (work) {
  RetainedWork.some => 'Este teléfono guarda trabajo sin enviar',
  RetainedWork.possible => 'Este teléfono puede guardar trabajo sin enviar',
};

String deviceWorkMessage(RetainedWork work) => switch (work) {
  RetainedWork.some =>
    'Una cuenta que ya no está en sesión dejó capturas o borradores sin '
        'enviar. Siguen cifrados: solo esa cuenta puede verlos y enviarlos al '
        'volver a iniciar sesión. $_keepInstalled',
  RetainedWork.possible =>
    'Una cuenta que ya no está en sesión pudo dejar capturas o borradores '
        'sin enviar. Si los dejó, siguen cifrados y solo esa cuenta puede '
        'verlos y enviarlos. $_keepInstalled',
};

const String pendingClosureTitle = 'Falta confirmar un cierre de sesión';

const String pendingClosureText =
    'El cierre de una sesión anterior de este teléfono aún no se confirma en '
    'el servidor. Se completará cuando haya conexión.';

const String pendingClosureRetryLabel = 'Reintentar ahora';
