import 'package:http/http.dart' as http;

import '../api/api_client.dart';
import '../api/api_result.dart';
import 'genealogy.dart';

Future<GenealogyResult> loadGenealogy({
  required ApiClient api,
  required String ranchId,
  required String animalId,
  required bool Function() isCurrent,
}) async {
  try {
    final client = await api.forDelivery(isCurrent);
    if (client == null) return const GenealogyNotAllowed();
    final result = await client.get(
      'ranches/$ranchId/animals/$animalId/genealogy/',
      canSend: isCurrent,
    );
    if (!isCurrent()) return const GenealogyNotAllowed();
    return switch (result) {
      ApiSuccess(data: final Map<String, Object?> data)
          when data['animal_id'] is String &&
              data['requested_animal_id'] == animalId &&
              data['nodos'] is List &&
              data['vinculos'] is List =>
        GenealogyLoaded(buildPedigree(animalId, data)),
      ApiNormalizedError(statusCode: 401 || 403 || 404) =>
        const GenealogyNotAllowed(),
      ApiTransportError() => const GenealogyOffline(),
      _ => GenealogyFailed(requestId: result.requestId),
    };
  } on http.ClientException {
    return isCurrent() ? const GenealogyOffline() : const GenealogyNotAllowed();
  }
}
