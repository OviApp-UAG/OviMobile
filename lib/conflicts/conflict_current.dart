/// Consulta del valor vigente de un registro en conflicto (MOB-023).
///
/// ADR-002, «Conflictos y sincronización»: «Si el acceso sigue vigente se
/// consulta la versión actual y se pide revisar antes de reenviar; no se
/// sobrescribe automáticamente. Si el acceso fue retirado, rigen la
/// recepción restringida y protección de datos de la sección 4, sin
/// descargar la ficha».
///
/// La respuesta de un 409 no trae la versión vigente ni copias del registro
/// (ADR-002: «no se agregan versiones ni copias del registro a `details`»),
/// así que se pide con la consulta ordinaria del recurso, que aplica los
/// permisos de hoy. Lo que la persona ya no puede leer no se muestra.
library;

import '../api/api_client.dart';
import '../api/api_result.dart';
import '../api/user_messages.dart';

/// Resultado de consultar el valor vigente.
sealed class ConflictCurrent {
  const ConflictCurrent();
}

/// El servidor entregó el registro vigente.
final class ConflictCurrentFound extends ConflictCurrent {
  ConflictCurrentFound({
    required this.version,
    required Map<String, Object?> values,
    this.updatedAt,
  }) : values = Map.unmodifiable(values);

  /// Versión vigente del registro. Es la base de la operación nueva.
  final int version;

  /// Última modificación, si el servidor la entrega.
  final DateTime? updatedAt;

  /// Campos del registro que se pueden mostrar, por su clave del contrato.
  final Map<String, Object?> values;
}

/// La captura no apunta a un registro que se pueda consultar.
final class ConflictCurrentNotApplicable extends ConflictCurrent {
  const ConflictCurrentNotApplicable();
}

/// La persona no puede consultar el registro: le falta la concesión, o el
/// servidor respondió 403 o 404. No se muestra nada del valor vigente.
final class ConflictCurrentNotVisible extends ConflictCurrent {
  const ConflictCurrentNotVisible();
}

/// No se pudo consultar ahora: sin conexión, acceso vencido, servidor no
/// disponible o respuesta fuera del contrato.
final class ConflictCurrentUnavailable extends ConflictCurrent {
  const ConflictCurrentUnavailable({
    required this.message,
    this.supportReference,
  });

  /// Qué ocurrió y qué hacer, en lenguaje llano.
  final UserMessage message;

  /// Identificador de la consulta para soporte, si lo hay.
  final String? supportReference;
}

/// Consulta registros vigentes. Las pruebas usan dobles propios.
abstract interface class ConflictCurrentReader {
  /// Ficha vigente del animal [animalId] del rancho [ranchId] (`GET A/`).
  ///
  /// De la ficha solo se conservan los campos de [fields]; todo lo demás
  /// que entregue el servidor se descarta al leer. Nunca lanza por fallos
  /// de comunicación.
  Future<ConflictCurrent> readAnimal({
    required String ranchId,
    required String animalId,
    required List<String> fields,
  });
}

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Consulta registros vigentes en OviAPI con [ApiClient].
final class ApiConflictCurrentReader implements ConflictCurrentReader {
  const ApiConflictCurrentReader(this._client);

  final ApiClient _client;

  @override
  Future<ConflictCurrent> readAnimal({
    required String ranchId,
    required String animalId,
    required List<String> fields,
  }) async {
    // Nunca se arma una ruta con un texto que no sea un identificador.
    if (!_uuid.hasMatch(ranchId) || !_uuid.hasMatch(animalId)) {
      return _unexpected(null);
    }
    final result = await _client.get('ranches/$ranchId/animals/$animalId/');
    return switch (result) {
      ApiSuccess(statusCode: 200, :final data) => _readAnimal(
        data,
        ranchId: ranchId,
        animalId: animalId,
        fields: fields,
        requestId: result.requestId,
      ),
      ApiSuccess() => _unexpected(result.requestId),
      // 403: visible pero sin facultad; 404: inexistente o fuera del ámbito
      // consultable. En ambos casos no hay nada que la persona pueda ver.
      ApiNormalizedError(statusCode: 403 || 404) =>
        const ConflictCurrentNotVisible(),
      ApiFailure() => ConflictCurrentUnavailable(
        message: describeApiFailure(result),
        supportReference: result.requestId,
      ),
    };
  }

  static ConflictCurrent _readAnimal(
    Object? data, {
    required String ranchId,
    required String animalId,
    required List<String> fields,
    required String? requestId,
  }) {
    if (data is! Map<String, Object?>) return _unexpected(requestId);
    final id = data['id'];
    final version = data['version'];
    final ranch = data['ranch_id'];
    // Una ficha de otro animal o de otro rancho no es la que se pidió: no se
    // muestra nada de ella.
    if (id is! String ||
        id.toLowerCase() != animalId.toLowerCase() ||
        version is! int ||
        version < 1 ||
        (ranch != null &&
            (ranch is! String ||
                ranch.toLowerCase() != ranchId.toLowerCase()))) {
      return _unexpected(requestId);
    }
    final updated = data['updated_at'];
    return ConflictCurrentFound(
      version: version,
      updatedAt: updated is String ? DateTime.tryParse(updated)?.toUtc() : null,
      values: {
        for (final field in fields)
          if (data[field] case String() || num() || bool()) field: data[field],
      },
    );
  }

  static ConflictCurrentUnavailable _unexpected(String? requestId) =>
      ConflictCurrentUnavailable(
        message: describeApiFailure(
          ApiOutOfContract(
            statusCode: 200,
            problem: ApiContractProblem.unrecognizedJson,
            requestId: requestId,
          ),
        ),
        supportReference: requestId,
      );
}
