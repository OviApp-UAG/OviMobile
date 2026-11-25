/// Fallos tipados al abrir o preparar el almacenamiento local.
///
/// Ninguno de estos fallos borra, recrea ni degrada la base: cuando ocurren,
/// el archivo y la información pendiente quedan exactamente como estaban.
/// Sus textos son para el equipo; la interfaz usa sus propios mensajes.
library;

/// No hay acceso vigente a esta apertura local.
final class LocalAccessDenied implements Exception {
  const LocalAccessDenied();

  @override
  String toString() => 'El acceso al almacenamiento local no está autorizado.';
}

sealed class LocalStoreFailure implements Exception {
  const LocalStoreFailure(this.description);

  /// Descripción para el equipo. Nunca incluye claves ni contenido guardado.
  final String description;

  @override
  String toString() => '$runtimeType: $description';
}

/// Una migración falló; se revirtió completa y la base sigue en [fromVersion].
final class MigrationFailed extends LocalStoreFailure {
  const MigrationFailed({
    required this.fromVersion,
    required this.toVersion,
    this.failedVersion,
    this.cause,
  }) : super('No se pudo migrar el almacenamiento local.');

  final int fromVersion;
  final int toVersion;

  /// Migración que lanzó el error, si se conoce.
  final int? failedVersion;

  /// Error original, para diagnóstico.
  final Object? cause;
}

/// La base fue creada por una versión más nueva de la aplicación.
///
/// No se intenta degradarla ni recrearla: se rechaza sin modificarla.
final class SchemaNewerThanApp extends LocalStoreFailure {
  const SchemaNewerThanApp({required this.found, required this.supported})
    : super('El almacenamiento local es de una versión más nueva.');

  final int found;
  final int supported;
}

/// El archivo no pertenece a la cuenta que intenta abrirlo, o no se reconoce.
final class AccountMismatch extends LocalStoreFailure {
  const AccountMismatch()
    : super('El almacenamiento local no corresponde a esta cuenta.');
}

/// El almacén seguro del sistema no entregó la clave de la base.
final class KeyUnavailable extends LocalStoreFailure {
  const KeyUnavailable({this.cause})
    : super('La clave del almacenamiento local no está disponible.');

  final Object? cause;
}

/// No se pudo abrir o leer el archivo (por ejemplo, clave incorrecta).
final class OpenFailed extends LocalStoreFailure {
  const OpenFailed({this.cause})
    : super('No se pudo abrir el almacenamiento local.');

  final Object? cause;
}

/// El adaptador no pudo confirmar el cierre. No se conserva su mensaje,
/// que podría contener rutas, SQL u otros datos privados.
final class CloseUncertain extends LocalStoreFailure {
  CloseUncertain(Object cause)
    : causeType = cause.runtimeType,
      super('No se pudo confirmar el cierre del almacenamiento local.');

  final Type causeType;
}

/// Una operación con el mismo `operation_id` ya está en la cola.
///
/// La operación existente no se sobrescribe.
final class DuplicateOperation implements Exception {
  const DuplicateOperation(this.operationId);

  final String operationId;

  @override
  String toString() => 'DuplicateOperation: el identificador ya existe.';
}

/// El registro pedido no existe en el rancho indicado.
///
/// Es la misma respuesta para un identificador inexistente y para uno de otro
/// rancho: un ámbito ajeno nunca se distingue de uno vacío.
final class LocalRecordNotFound implements Exception {
  const LocalRecordNotFound(this.what);

  final String what;

  @override
  String toString() => 'LocalRecordNotFound: $what';
}

/// El identificador elegido ya está en uso y no puede reutilizarse.
final class LocalIdentityConflict implements Exception {
  const LocalIdentityConflict(this.what);

  final String what;

  @override
  String toString() => 'LocalIdentityConflict: $what';
}
