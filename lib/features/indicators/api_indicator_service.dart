import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/user_messages.dart';
import 'indicator_models.dart';
import 'indicator_service.dart';

String indicatorsPath(String ranchId) =>
    'ranches/${Uri.encodeComponent(ranchId)}/indicators/';

/// Consulta la vista de indicadores del rancho activo. Los snapshots se
/// muestran cuando el contrato los incluye; DOC-002 §1.6.10 no define rutas
/// de creación o consulta separadas para snapshots.
final class ApiIndicatorService implements IndicatorService {
  const ApiIndicatorService(this._client);
  final ApiClient _client;

  @override
  Future<IndicatorListResult> loadIndicators({required String ranchId}) async {
    final result = await _client.get(indicatorsPath(ranchId));
    switch (result) {
      case ApiSuccess(statusCode: 200, data: final List<Object?> data):
        final indicators = <RanchIndicator>[];
        for (final item in data) {
          final indicator = RanchIndicator.tryParse(item);
          if (indicator == null ||
              (indicator.ranchId != null && indicator.ranchId != ranchId)) {
            return IndicatorListFailed(
              message: _unrecognizedResponse,
              supportReference: result.requestId,
            );
          }
          indicators.add(indicator);
        }
        return IndicatorListLoaded(List.unmodifiable(indicators));
      case ApiSuccess():
        return IndicatorListFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return IndicatorListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }
}

const UserMessage _unrecognizedResponse = UserMessage(
  title: 'El servidor respondió con indicadores que esta versión no reconoce.',
  action: 'Actualiza la aplicación o avisa a soporte.',
);
