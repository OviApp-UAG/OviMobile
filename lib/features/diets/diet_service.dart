/// Interfaz de nutrición que usa MOB-033 y sus resultados.
///
/// Rutas de DOC-002 §1.6.8, relativas a `/api/v1/ranches/{ranch_id}/`:
/// `GET nutrition-profiles/`, `GET formulas/`, `POST formula-evaluations/`,
/// `POST nutrition-profiles/{id}/validate/`, `POST formulas/{id}/validate/`
/// y `GET`/`POST animals/{animal_id}/diet-assignments/`.
library;

import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'diet_models.dart';

/// Tamaño de página de las consultas (ADR-003 admite hasta 100).
const int dietPageSize = 100;

/// Consultas y escrituras en línea de nutrición del rancho indicado. Nunca
/// lanza por fallos de comunicación y no reintenta por su cuenta: los
/// reintentos los decide `PendingDietWrites` (ADR-005).
abstract interface class DietService {
  Future<DietListResult<NutritionProfileView>> listProfiles({
    required String ranchId,
  });

  Future<DietListResult<FormulaVersionView>> listFormulas({
    required String ranchId,
  });

  /// Ingredientes del rancho (`GET R/ingredients/`), para nombrar las
  /// restricciones de un perfil.
  Future<DietListResult<IngredientNameView>> listIngredients({
    required String ranchId,
  });

  /// Una versión concreta de fórmula (`GET R/formulas/{id}/?version=`), para
  /// conocer la condición de una dieta cuya fórmula no está en la lista.
  /// `null` si no se pudo obtener; nunca lanza.
  Future<FormulaVersionView?> fetchFormula({
    required String ranchId,
    required String formulaId,
    required int version,
  });

  Future<DietListResult<DietAssignmentView>> listAssignments({
    required String ranchId,
    required String animalId,
  });

  /// Envía una sola vez la escritura [path] con [body] (que ya lleva su
  /// `operation_id`).
  Future<DietSendResult> send({
    required String path,
    required Map<String, Object?> body,
    required String operationId,
  });

  /// Consulta el acuse de [operationId] (`GET sync/operations/{id}/`).
  Future<ReceiptLookupResult> lookup(String operationId);
}

sealed class DietListResult<T> {
  const DietListResult();
}

final class DietListLoaded<T> extends DietListResult<T> {
  const DietListLoaded(this.items, {this.hasMore = false});

  final List<T> items;

  /// Hay más elementos que los de la primera página.
  final bool hasMore;
}

/// La cuenta no puede consultar esto en el rancho (403/404).
final class DietListWithheld<T> extends DietListResult<T> {
  const DietListWithheld({this.supportReference});
  final String? supportReference;
}

final class DietListFailed<T> extends DietListResult<T> {
  const DietListFailed({required this.message, this.supportReference});
  final UserMessage message;
  final String? supportReference;
}

/// Resultado de un envío.
sealed class DietSendResult {
  const DietSendResult({this.supportReference});
  final String? supportReference;
}

/// 200/201 con acuse de esta operación (o sin acuse) y `data`.
final class DietSendAccepted extends DietSendResult {
  const DietSendAccepted({required this.data, super.supportReference});
  final Object? data;
}

/// 202: recibida para revisión; no aplicada.
final class DietSendUnderReview extends DietSendResult {
  const DietSendUnderReview({super.supportReference});
}

/// 4xx conocido: el servidor no aplicó esta solicitud.
final class DietSendRejected extends DietSendResult {
  const DietSendRejected({
    required this.message,
    this.details = const [],
    this.serverMessage,
    super.supportReference,
  });
  final UserMessage message;
  final List<ApiErrorDetail> details;
  final String? serverMessage;
}

/// 409 `IDEMPOTENCY_CONFLICT`: el identificador ya tenía otro contenido.
final class DietSendIdempotencyConflict extends DietSendResult {
  const DietSendIdempotencyConflict({
    required this.message,
    super.supportReference,
  });
  final UserMessage message;
}

/// 401/429: el servidor no procesó la solicitud.
final class DietSendNotProcessed extends DietSendResult {
  const DietSendNotProcessed({required this.message, super.supportReference});
  final UserMessage message;
}

/// Transporte, 5xx o respuesta fuera de contrato: no se sabe si se aplicó.
final class DietSendUnknown extends DietSendResult {
  const DietSendUnknown({required this.message, super.supportReference});
  final UserMessage message;
}

/// Servicio de nutrición disponible para las pantallas.
class DietServiceScope extends InheritedWidget {
  const DietServiceScope({
    super.key,
    required this.service,
    required super.child,
  });

  final DietService? service;

  static DietService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DietServiceScope>()?.service;

  @override
  bool updateShouldNotify(DietServiceScope oldWidget) =>
      service != oldWidget.service;
}
