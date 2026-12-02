import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/exports/export_models.dart';
import 'package:ovimobile/features/exports/export_service.dart';
import 'package:ovimobile/storage/download_repository.dart';

void main() {
  final now = DateTime.utc(2026, 11, 30, 12);
  final service = ExportService();

  test('exportación en línea incluye corte/versiones y campos permitidos', () {
    final result = service.createOnline(
      ExportDataset(
        ranchId: 'ranch-a',
        ranchName: 'Rancho A',
        cutAt: now,
        permissions: {'data.export', 'animals.view'},
        rows: [
          ExportRow('animals', {
            'id': 'animal-a',
            'folio': 'OV-1',
            'sexo': 'FEMALE',
            'importe_mxn': 999,
            'token': 'secret-token',
            'evidence_url': 'https://public.invalid/evidence',
          }),
        ],
      ),
      {'data.export', 'animals.view'},
    );
    final content = utf8.decode(result.bytes, allowMalformed: true);
    expect(result.bytes.take(4), [0x50, 0x4b, 0x03, 0x04]);
    expect(content, contains('API-053'));
    expect(content, contains('2026-11-30T12:00:00.000Z'));
    expect(content, contains('OV-1'));
    expect(content, isNot(contains('importe_mxn')));
    expect(content, isNot(contains('secret-token')));
    expect(content, isNot(contains('https://public.invalid')));
    expect(content, isNot(contains('evidence_url')));
  });

  test('offline requiere descarga activa, del mismo rancho y vigente', () {
    expect(
      () => service.createOffline(
        activeRanchId: 'ranch-a',
        ranchName: 'Rancho A',
        activePermissions: {'data.export', 'animals.view'},
        package: null,
        records: const [],
        now: now,
      ),
      throwsA(isA<ExportNotAllowed>()),
    );
    final package = DownloadPackage(
      downloadId: 'download-a',
      ranchId: 'ranch-a',
      schemaVersion: 3,
      asOf: DateTime.utc(2026, 11, 20),
      offlineExpiresAt: DateTime.utc(2026, 12, 1),
      status: DownloadStatus.active,
      manifest: const {},
    );
    final result = service.createOffline(
      activeRanchId: 'ranch-a',
      ranchName: 'Rancho A',
      activePermissions: {'data.export', 'animals.view'},
      package: package,
      records: const [
        DownloadRecord(
          section: 'animals',
          resourceId: 'a',
          payload: {'folio': 'OV-1'},
        ),
      ],
      now: now,
    );
    expect(result.copyLabel, staleCopyLabel);
    expect(result.cutAt, package.asOf);
    expect(
      utf8.decode(result.bytes, allowMalformed: true),
      contains(staleCopyLabel),
    );
    expect(
      () => service.createOffline(
        activeRanchId: 'ranch-b',
        ranchName: 'Rancho B',
        activePermissions: {'data.export', 'animals.view'},
        package: package,
        records: const [],
        now: now,
      ),
      throwsA(isA<ExportNotAllowed>()),
    );
  });
}
