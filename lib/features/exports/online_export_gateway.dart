import '../../api/api_client.dart';
import '../../api/api_result.dart';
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
    if (!permissions.contains('data.export')) {
      throw const ExportNotAllowed('Tu permiso actual no permite exportar.');
    }
    final sections = <String>[
      if (permissions.contains('animals.view')) ...[
        'animals',
        'births',
        'weights',
        'health',
      ],
      if (permissions.contains('finance.view')) 'finance',
      if (permissions.contains('movements.prepare') ||
          permissions.contains('movements.confirm'))
        'movements',
    ];
    if (sections.isEmpty) {
      throw const ExportNotAllowed(
        'No hay secciones autorizadas para exportar.',
      );
    }
    final root = 'ranches/$ranchId/exports/';
    final prepared = await _api.post(
      root,
      body: {
        'sections': sections,
        'fecha_corte': cutAt.toUtc().toIso8601String(),
      },
    );
    final preparedData = _object(
      prepared,
      'No se pudo preparar la exportación.',
    );
    final exportId = preparedData['id'];
    if (exportId is! String || exportId.isEmpty) {
      throw const ExportNotAllowed(
        'La API no devolvió un identificador de exportación válido.',
      );
    }

    final manifestResult = await _api.get('$root$exportId/');
    final manifestData = _object(
      manifestResult,
      'No se pudo leer el manifiesto de exportación.',
    );
    final manifest = _asMap(
      manifestData['manifiesto'] ?? manifestData['manifest'] ?? manifestData,
    );
    final rawCut = manifest['fecha_corte'] ?? manifest['cut_at'];
    final serverCut = rawCut is String ? DateTime.tryParse(rawCut) : null;
    final versions = _asMap(manifest['versiones'] ?? manifest['versions']);
    final templateVersion =
        versions['plantilla'] ??
        versions['template'] ??
        manifest['version_plantilla'];
    final contractVersion =
        versions['contrato'] ??
        versions['contract'] ??
        manifest['version_contrato'];
    if (serverCut == null ||
        serverCut.toUtc() != cutAt.toUtc() ||
        templateVersion is! String ||
        templateVersion.isEmpty ||
        contractVersion is! String ||
        contractVersion.isEmpty) {
      throw const ExportNotAllowed(
        'El manifiesto no coincide con el corte o no incluye versiones.',
      );
    }
    final rawFiles = manifest['archivos'] ?? manifest['files'];
    if (rawFiles is! List || rawFiles.length != 1 || rawFiles.single is! Map) {
      throw const ExportNotAllowed(
        'La exportación está fragmentada; no se descargó ningún fragmento parcial.',
      );
    }
    final file = _asMap(rawFiles.single);
    final partNumber = file['part_number'] ?? file['numero_parte'];
    if (partNumber is! int || partNumber < 1) {
      throw const ExportNotAllowed(
        'El manifiesto no identifica una parte descargable.',
      );
    }
    final binary = await _api.postBytes(
      '$root$exportId/download/',
      body: {'part_number': partNumber},
    );
    if (binary is! ApiBytesResponse || binary.bytes.isEmpty) {
      throw const ExportNotAllowed(
        'La descarga temporal de la exportación no devolvió un archivo.',
      );
    }
    final bytes = binary.bytes;
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4b) {
      throw const ExportNotAllowed(
        'El archivo descargado no tiene formato XLSX.',
      );
    }
    final fileName = file['nombre'] ?? file['filename'];
    final safeName =
        fileName is String && fileName.toLowerCase().endsWith('.xlsx')
        ? fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
        : 'OviApp_exportacion.xlsx';
    return GeneratedExport(
      fileName: safeName,
      bytes: bytes,
      cutAt: serverCut,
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

  Map<String, Object?> _asMap(Object? value) =>
      value is Map<String, Object?> ? value : const {};
}
