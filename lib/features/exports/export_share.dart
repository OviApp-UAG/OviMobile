import 'package:flutter/services.dart';

import 'export_models.dart';

abstract interface class ExportSharePort {
  Future<void> share(GeneratedExport file);
}

class NativeExportShare implements ExportSharePort {
  static const _channel = MethodChannel('com.oviapp/exports');
  @override
  Future<void> share(GeneratedExport file) =>
      _channel.invokeMethod<void>('shareFile', {
        'name': file.fileName,
        'mimeType':
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'bytes': file.bytes,
      });
}
