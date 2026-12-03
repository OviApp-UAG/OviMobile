import 'package:crypto/crypto.dart';

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/contract_reader.dart';
import '../../api/operation_id.dart';
import 'export_models.dart';
import 'export_service.dart';

abstract interface class OnlineExportGateway {
  Future<GeneratedExport> export({
    required String ranchId,
    required String ranchName,
    required Set<String> permissions,
    required DateTime cutAt,
  });
}

/// API-053 adapter for the documented prepare → manifest → temporary part
/// download flow. It never writes the temporary download address to a file.
class ApiOnlineExportGateway implements OnlineExportGateway {
  ApiOnlineExportGateway(this._api);
  final ApiClient _api;

  @override
  Future<GeneratedExport> export({
    required String ranchId,
    required String ranchName,
    required Set<String> permissions,
    required DateTime cutAt,
  }) async {
    if (!canRequestApiExport(permissions)) {
      throw const ExportNotAllowed('Tu permiso actual no permite exportar.');
    }
    final sections = <String>[
      if (permissions.contains('animal.read')) 'ANIMALS',
      if (permissions.containsAll({'animal.read', 'movement.read'})) 'STAYS',
      if (permissions.contains('measurement.read')) 'MEASUREMENTS',
      if (permissions.containsAll({'reproduction.read', 'birth.read'}))
        'REPRODUCTION',
      if (permissions.contains('health.read')) 'HEALTH',
      if (permissions.contains('finance.view')) 'FINANCES',
    ];
    if (sections.isEmpty) {
      throw const ExportNotAllowed(
        'No hay secciones autorizadas para exportar.',
      );
    }
    final root = 'ranches/$ranchId/exports/';
    final date = cutAt.toIso8601String().split('T').first;
    final prepared = await _api.post(
      root,
      body: {
        'operation_id': newOperationId(),
        'sections': sections,
        'fecha_corte': date,
      },
    );
    final preparedData = _object(
      prepared,
      'No se pudo preparar la exportación.',
    );
    final exportId = preparedData['id'];
    if (exportId is! String || !isOperationId(exportId)) {
      throw const ExportNotAllowed('No pudimos confirmar la exportación.');
    }

    final manifestResult = await _api.get('$root$exportId/');
    final manifestData = _object(
      manifestResult,
      'No se pudo leer el manifiesto de exportación.',
    );
    final scope = manifestData['alcance'];
    if (manifestData['id'] != exportId ||
        manifestData['fecha_corte'] != date ||
        manifestData['schema_version'] != 'DOC-005-1.0' ||
        scope is! Map<String, Object?> ||
        scope['tipo'] != 'RANCH' ||
        scope['ranch_id'] != ranchId) {
      throw const ExportNotAllowed(
        'No pudimos comprobar los datos del archivo para este rancho.',
      );
    }
    final rawFiles = manifestData['parts'];
    if (rawFiles is! List ||
        rawFiles.length != 1 ||
        (manifestData['manifest_parts'] is List &&
            (manifestData['manifest_parts'] as List).isNotEmpty)) {
      throw const ExportNotAllowed(
        'El servidor preparó varios archivos. Esta pantalla admite exportaciones de un solo archivo.',
      );
    }
    final file = rawFiles.single;
    if (file is! Map<String, Object?> ||
        file['part_number'] != 1 ||
        file['bytes'] is! int ||
        file['sha256'] is! String) {
      throw const ExportNotAllowed(
        'No pudimos comprobar el archivo preparado.',
      );
    }
    final downloadPath = '$root$exportId/download/';
    final ticket = _object(
      await _api.post(downloadPath, body: {'part_number': 1}),
      'No pudimos solicitar el acceso temporal al archivo.',
    );
    final path = ticket['url'];
    final expiry = ticket['expires_at'];
    final validThrough = expiry is String ? DateTime.tryParse(expiry) : null;
    final prefix = '/api/v1/$downloadPath';
    if (ticket['part_number'] != 1 ||
        path is! String ||
        !path.startsWith(prefix) ||
        validThrough == null ||
        !validThrough.isAfter(DateTime.now())) {
      throw const ExportNotAllowed(
        'El acceso al archivo ya no está disponible.',
      );
    }
    final tail = path.substring(prefix.length);
    if (!RegExp(r'^[A-Za-z0-9_.:-]+/$').hasMatch(tail)) {
      throw const ExportNotAllowed(
        'No pudimos comprobar el acceso al archivo.',
      );
    }
    final binary = await _api.getBytes('$downloadPath$tail');
    if (binary is! ApiBytesResponse || binary.bytes.isEmpty) {
      throw const ExportNotAllowed(
        'La descarga temporal de la exportación no devolvió un archivo.',
      );
    }
    final bytes = binary.bytes;
    if (bytes.length < 4 ||
        bytes[0] != 0x50 ||
        bytes[1] != 0x4b ||
        bytes.length != file['bytes'] ||
        sha256.convert(bytes).toString() != file['sha256']) {
      throw const ExportNotAllowed(
        'El archivo llegó incompleto o dañado. Vuelve a preparar la exportación.',
      );
    }
    return GeneratedExport(
      fileName: 'OviApp_exportacion_$date.xlsx',
      bytes: bytes,
      cutAt: DateTime.parse(date),
      offline: false,
      ranchName: ranchName,
    );
  }

  Map<String, Object?> _object(ApiResult result, String fallback) {
    if (result is ApiSuccess && result.data is Map<String, Object?>) {
      return result.data! as Map<String, Object?>;
    }
    throw ExportNotAllowed(fallback);
  }
}
