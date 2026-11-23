import '../api/user_messages.dart';
import 'ranch_models.dart';
import 'ranch_service.dart';

/// Servicio de demostración para crear ranchos. Solo lo usa la entrada de
/// desarrollo `lib/main_dev.dart`; la entrada normal nunca lo crea.
///
/// - No llama a la red ni guarda nada: los ranchos existen solo en memoria
///   mientras la aplicación de demostración está abierta.
/// - Devuelve un [RanchRecord] con los datos capturados y un identificador
///   de ejemplo.
/// - Responde a un `operationId` repetido como lo hace el servidor
///   (ADR-005): con el mismo contenido devuelve el mismo rancho; con otro
///   contenido responde conflicto de idempotencia y no crea nada.
/// - Para poder mostrar la advertencia de coincidencia, marca
///   `possibleCoincidence: true` cuando el nombre capturado es igual (sin
///   distinguir mayúsculas ni espacios) al de un rancho creado antes en esta
///   misma demostración. No compara con nada más ni revela ese otro rancho.
final class PreviewRanchService implements RanchService {
  PreviewRanchService({this.delay = const Duration(milliseconds: 400)});

  /// Espera simulada antes de responder, para ver el indicador de envío.
  final Duration delay;

  final Map<String, ({RanchDraft draft, RanchCreated result})> _byOperation =
      {};
  final Set<String> _createdNames = {};

  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) async {
    await Future<void>.delayed(delay);
    final repeated = _byOperation[operationId];
    if (repeated != null) {
      if (repeated.draft.sameContentAs(draft)) {
        return repeated.result;
      }
      return RanchCreationConflict(message: _conflictMessage);
    }

    final key = _normalize(draft.name);
    final coincidence = _createdNames.contains(key);
    _createdNames.add(key);

    final created = RanchCreated(
      ranch: RanchRecord(
        id: 'rancho-demostracion-${_byOperation.length + 1}',
        version: 1,
        name: draft.name,
        country: draft.country,
        state: draft.state,
        municipality: draft.municipality,
        locality: draft.locality,
        locationDescription: draft.locationDescription,
        timezone: draft.timezone,
        upp: draft.upp,
      ),
      possibleCoincidence: coincidence,
    );
    _byOperation[operationId] = (draft: draft, result: created);
    return created;
  }

  /// El mismo mensaje del catálogo que se muestra con OviAPI.
  static final UserMessage _conflictMessage = describeErrorCode(
    'IDEMPOTENCY_CONFLICT',
  );

  static String _normalize(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'\s+'), '');
}
