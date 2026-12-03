import '../../storage/download_repository.dart';
import 'export_models.dart';
import 'xlsx_writer.dart';

bool canRequestApiExport(Set<String> permissions) =>
    permissions.contains('export.read_allowed') &&
    permissions.contains('export.execute');

bool canExportData(Set<String> permissions) =>
    canRequestApiExport(permissions) || permissions.contains('data.export');

bool _canExportSection(String section, Set<String> permissions) {
  if (canRequestApiExport(permissions)) {
    final read = switch (section) {
      'animals' => 'animal.read',
      'births' => 'birth.read',
      'weights' => 'measurement.read',
      'health' => 'health.read',
      'finance' => 'finance.view',
      'movements' => 'movement.read',
      _ => null,
    };
    return read != null && permissions.contains(read);
  }
  return switch (section) {
    'animals' ||
    'births' ||
    'weights' ||
    'health' => permissions.contains('animals.view'),
    'finance' => permissions.contains('finance.view'),
    'movements' =>
      permissions.contains('movements.prepare') ||
          permissions.contains('movements.confirm'),
    _ => false,
  };
}

const Map<String, Set<String>> _allowedFields = {
  'animals': {
    'id',
    'version',
    'folio',
    'sexo',
    'raza_codigo',
    'color_codigo',
    'fecha_ingreso',
    'fecha_nacimiento',
    'edad_estimada',
    'estado_inventario',
    'etapa',
    'condicion',
    'estado_registro',
    'madre',
    'padre',
    'corral_id',
  },
  'births': {
    'id',
    'version',
    'fecha_efectiva',
    'madre_id',
    'crias',
    'nacidos_vivos',
    'mortinatos',
    'motivo_historico',
  },
  'weights': {
    'id',
    'version',
    'animal_id',
    'fecha_efectiva',
    'peso_kg',
    'hito',
  },
  'health': {
    'id',
    'version',
    'animal_id',
    'fecha_efectiva',
    'producto',
    'cantidad',
    'unidad',
    'via',
    'motivo',
    'proxima_fecha',
  },
  'finance': {
    'id',
    'version',
    'fecha_hecho',
    'fecha_pago',
    'tipo',
    'categoria',
    'descripcion',
    'importe_mxn',
    'contraparte_ref',
    'animal_o_lote_ref',
    'estado_pago',
  },
  'movements': {
    'id',
    'version',
    'animal_id',
    'tipo',
    'fecha_efectiva',
    'origen_ref',
    'destino_ref',
    'estado',
    'responsable_ref',
  },
};

final class ExportNotAllowed implements Exception {
  const ExportNotAllowed(this.message);
  final String message;
  @override
  String toString() => message;
}

class ExportService {
  ExportService({XlsxWriter? writer}) : _writer = writer ?? XlsxWriter();
  final XlsxWriter _writer;

  GeneratedExport createOnline(
    ExportDataset dataset,
    Set<String> activePermissions,
  ) {
    if (!canExportData(activePermissions)) {
      throw const ExportNotAllowed('Tu permiso actual no permite exportar.');
    }
    final filtered = _filter(dataset, activePermissions);
    return _generate(filtered);
  }

  GeneratedExport createOffline({
    required String activeRanchId,
    required String ranchName,
    required Set<String> activePermissions,
    required DownloadPackage? package,
    required List<DownloadRecord> records,
    required DateTime now,
  }) {
    if (!canExportData(activePermissions)) {
      throw const ExportNotAllowed('Tu permiso actual no permite exportar.');
    }
    if (package == null ||
        package.status != DownloadStatus.active ||
        package.ranchId != activeRanchId ||
        package.offlineExpiresAt == null ||
        !package.offlineExpiresAt!.isAfter(now)) {
      throw const ExportNotAllowed(
        'Se requiere una descarga local autorizada y vigente para el rancho activo.',
      );
    }
    final dataset = ExportDataset(
      ranchId: activeRanchId,
      ranchName: ranchName,
      cutAt: package.asOf,
      permissions: activePermissions,
      offline: true,
      rows: [
        for (final record in records) ExportRow(record.section, record.payload),
      ],
    );
    return _generate(_filter(dataset, activePermissions));
  }

  ExportDataset _filter(ExportDataset dataset, Set<String> permissions) {
    final rows = <ExportRow>[];
    for (final row in dataset.rows) {
      if (!_canExportSection(row.section, permissions)) continue;
      final allowed = _allowedFields[row.section]!;
      final fields = <String, Object?>{};
      for (final entry in row.fields.entries) {
        if (!allowed.contains(entry.key)) continue;
        if (row.section == 'health' &&
            !permissions.contains('health.edit') &&
            const {
              'producto',
              'cantidad',
              'unidad',
              'via',
            }.contains(entry.key)) {
          continue;
        }
        fields[entry.key] = _safe(entry.value);
      }
      rows.add(ExportRow(row.section, fields));
    }
    return ExportDataset(
      ranchId: dataset.ranchId,
      ranchName: dataset.ranchName,
      cutAt: dataset.cutAt,
      permissions: permissions,
      rows: rows,
      offline: dataset.offline,
    );
  }

  Object? _safe(Object? value) {
    if (value is Map) {
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        if (entry.key is! String) continue;
        final key = entry.key as String;
        final normalized = key.toLowerCase();
        if (_forbiddenKey(normalized)) continue;
        result[key] = _safe(entry.value);
      }
      return result;
    }
    if (value is List) return [for (final item in value) _safe(item)];
    if (value is String &&
        (value.contains('://') || value.startsWith('www.'))) {
      return '[omitido]';
    }
    return value;
  }

  bool _forbiddenKey(String key) =>
      key.contains('token') ||
      key.contains('secret') ||
      key.contains('password') ||
      key.contains('credential') ||
      key.contains('evidence') ||
      key.contains('url') ||
      key.contains('signed_link') ||
      key.contains('aws');

  GeneratedExport _generate(ExportDataset dataset) {
    final safeName = dataset.ranchName.replaceAll(
      RegExp(r'[^A-Za-z0-9_-]+'),
      '_',
    );
    final cut = dataset.cutAt.toUtc().toIso8601String().replaceAll(':', '-');
    return GeneratedExport(
      fileName: 'OviApp_${safeName}_$cut.xlsx',
      bytes: _writer.write(dataset),
      cutAt: dataset.cutAt,
      offline: dataset.offline,
      ranchName: dataset.ranchName,
    );
  }
}
