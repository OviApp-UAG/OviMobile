/// Puertos del cierre y cambio voluntario de sesión (MOB-022).
///
/// Reglas de negocio 2.5 y 4.3 y ADR-004 («Cerrar sesión sin red…»): cerrar
/// sesión conserva los pendientes cifrados y ligados a su cuenta, retira las
/// credenciales ordinarias del cliente y revoca la sesión del dispositivo en
/// el servidor cuando hay conexión. Nada de lo que hay aquí borra capturas.
library;

/// Lo que una cuenta conserva en el teléfono sin resolver. Solo conteos:
/// ningún contenido, folio ni nombre.
final class PendingWork {
  const PendingWork({
    this.unsent = 0,
    this.open = 0,
    this.drafts = 0,
    this.complete = true,
  });

  /// No se pudo contar nada.
  const PendingWork.unknown()
    : unsent = 0,
      open = 0,
      drafts = 0,
      complete = false;

  /// Capturas confirmadas en el teléfono que el servidor todavía no acusa
  /// («En dispositivo» o «Enviando»).
  final int unsent;

  /// Capturas con acuse del servidor que siguen abiertas: pendiente de
  /// evidencia, en revisión, conflicto o rechazo.
  final int open;

  /// Borradores que la persona aún no confirma.
  final int drafts;

  /// `false` cuando puede haber más de lo contado (otro rancho de la cuenta,
  /// una sección que el acceso vigente no deja consultar o un almacenamiento
  /// que no está abierto).
  final bool complete;

  int get total => unsent + open + drafts;

  /// Se sabe que no queda nada.
  bool get isCertainlyEmpty => complete && total == 0;

  PendingWork operator +(PendingWork other) => PendingWork(
    unsent: unsent + other.unsent,
    open: open + other.open,
    drafts: drafts + other.drafts,
    complete: complete && other.complete,
  );
}

/// Cuenta que está por salir, tal como la ve un participante.
typedef ExitingSession = ({
  String accountId,

  /// Rancho activo, o `null` si no hay ninguno elegido.
  String? activeRanchId,

  /// Ranchos con vínculo activo de la cuenta.
  int ranchCount,
});

/// Módulo que guarda trabajo sin resolver de la cuenta en sesión o que
/// mantiene estado suyo en memoria (sincronización, escrituras en línea en
/// duda, capturas en curso).
///
/// Ningún participante borra nada durable al salir: lo guardado se queda
/// cifrado y ligado a su cuenta.
abstract interface class SessionExitParticipant {
  /// Cuenta lo que este módulo conserva de [session]. Sin contenido.
  Future<PendingWork> pendingWork(ExitingSession session);

  /// La cuenta [accountId] dejó de estar en sesión en este teléfono: el
  /// módulo deja de trabajar por ella y suelta de memoria lo que tenga suyo.
  /// Se llama después de retirar la sesión, también cuando el cambio no pasó
  /// por «Cerrar sesión».
  void release(String accountId);
}

/// Credenciales ordinarias de la sesión del teléfono (ADR-004,
/// «Almacenamiento en clientes»): acceso en memoria y renovación en el
/// almacén seguro del sistema.
abstract interface class SessionCredentialPort {
  /// Retira del cliente las credenciales ordinarias de [accountId] y entrega
  /// la renovación retirada, o `null` si no había.
  ///
  /// La renovación entregada solo se usa para revocar esa sesión en el
  /// servidor (`auth/logout/`): nunca vuelve a servir de acceso ni se asocia
  /// a otra cuenta.
  ///
  /// El puerto es por cuenta, no por sesión: quien lo implemente no debe
  /// dejar que esta llamada se cruce con el guardado de un inicio de sesión
  /// nuevo de la misma cuenta, porque retiraría las credenciales nuevas.
  Future<String?> surrender(String accountId);
}

/// Resultado de pedir al servidor que revoque la sesión del dispositivo.
enum RemoteRevocation {
  /// El servidor respondió 204: la sesión quedó revocada.
  confirmed,

  /// El servidor ya no reconoce la credencial (401): no puede usarse para
  /// entrar ni queda nada que revocar con ella.
  notRecognized,

  /// Sin respuesta utilizable (sin red, tiempo agotado, 404, 408, 429, 5xx o
  /// una respuesta fuera de contrato). Se reintenta al reconectar.
  unreachable,

  /// El servidor rechazó la solicitud por validación o permiso (400 o 403):
  /// repetirla no cambia nada.
  refused,
}

/// Revoca en el servidor la sesión del dispositivo (`POST auth/logout/`).
abstract interface class RemoteSessionRevoker {
  Future<RemoteRevocation> revoke(String refreshToken);
}

/// Almacén protegido propio de este módulo, con entradas independientes.
///
/// En el teléfono es el almacén seguro del sistema (Android Keystore), en un
/// espacio de nombres aparte del de las claves de las bases. Guarda el
/// material retenido para completar una revocación y el registro, sin
/// contenido, de que una cuenta dejó trabajo sin enviar.
abstract interface class SessionExitStore {
  /// Todas las entradas de este módulo.
  Future<Map<String, String>> readAll();

  Future<void> write(String entry, String value);

  Future<void> delete(String entry);
}
