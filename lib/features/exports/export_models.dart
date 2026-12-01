import 'dart:typed_data';

import '../../storage/download_repository.dart';

const exportTemplateVersion = '1.0';
const exportContractId = 'API-053';
const exportContractVersion = 'v1';
const staleCopyLabel = 'Copia local no actualizada';

/// Dataset limitado al rancho activo y a los permisos vigentes.
final class ExportDataset {
  ExportDataset({
    required this.ranchId,
    required this.ranchName,
    required this.cutAt,
    required Set<String> permissions,
    required Iterable<ExportRow> rows,
    this.offline = false,
  }) : rows = List.unmodifiable(rows),
       permissions = Set.unmodifiable(permissions);

  final String ranchId;
  final String ranchName;
  final DateTime cutAt;
  final Set<String> permissions;
  final List<ExportRow> rows;
  final bool offline;
}

final class ExportRow {
  ExportRow(this.section, Map<String, Object?> fields)
    : fields = Map.unmodifiable(fields);
  final String section;
  final Map<String, Object?> fields;
}

final class GeneratedExport {
  GeneratedExport({
    required this.fileName,
    required List<int> bytes,
    required this.cutAt,
    required this.offline,
    required this.ranchName,
  }) : bytes = Uint8List.fromList(bytes);
  final String fileName;
  final Uint8List bytes;
  final DateTime cutAt;
  final bool offline;
  final String ranchName;
  String get copyLabel => offline ? staleCopyLabel : 'Exportación autorizada';
}

/// Produces a download only from an already authorized local package.
abstract interface class OfflineExportSource {
  Future<(DownloadPackage, List<DownloadRecord>)?> readActive(String ranchId);
}
