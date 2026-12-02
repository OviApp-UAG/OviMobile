// Lectura del Movimiento y escrituras de transferencias (MOB-037) contra
// el ejemplo 1.6.14.D de DOC-002. Datos ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/transfers/transfer_models.dart';

const _transfer = '00000000-0000-4000-8000-00000000006e';
const _origin = '00000000-0000-4000-8000-000000000064';
const _destination = '00000000-0000-4000-8000-000000000065';
const _a = '00000000-0000-4000-8000-000000000066';
const _b = '00000000-0000-4000-8000-000000000067';
const _alert = '00000000-0000-4000-8000-000000000099';

Map<String, Object?> _movement({
  String status = 'ACCEPTED',
  Map<String, Object?> extra = const {},
}) => {
  'id': _transfer,
  'version': 3,
  'created_at': '2026-11-16T18:00:00Z',
  'updated_at': '2026-11-17T18:00:00Z',
  'tipo': 'TRANSFER',
  'animal_ids': [_a, _b],
  'origen_ranch_id': _origin,
  'destino_ranch_id': _destination,
  'fecha_entrega': '2026-11-17',
  'status': status,
  'folios_destino': [
    {'animal_id': _a, 'folio': 'DEST-001'},
    {'animal_id': _b, 'folio': 'DEST-002'},
  ],
  'expires_at': null,
  ...extra,
};

void main() {
  group('Movimiento (1.6.14.D)', () {
    test('lee el ejemplo aceptado con identidades y folios', () {
      final record = TransferRecord.tryParse(_movement())!;
      expect(record.status, TransferStatus.accepted);
      expect(record.animalIds, [_a, _b]);
      expect(record.isOrigin(_origin), isTrue);
      expect(record.isDestination(_destination), isTrue);
      expect(record.deliveryDate, const CalendarDate(2026, 11, 17));
      expect(record.destinationFolios.map((f) => f.folio), [
        'DEST-001',
        'DEST-002',
      ]);
      expect(record.alerts, isNull);
      expect(record.proposedVersions, isNull);
    });

    test('un estado desconocido no se interpreta como activo', () {
      final record = TransferRecord.tryParse(
        _movement(status: 'TRANSFERIDO_YA'),
      )!;
      expect(record.status, TransferStatus.unknown);
      expect(record.status.isClosed, isFalse);
      expect(record.status, isNot(TransferStatus.pendingAcceptance));
    });

    test('rechaza animales repetidos, identificadores sin forma y folios '
        'inválidos', () {
      expect(
        TransferRecord.tryParse(
          _movement(
            extra: {
              'animal_ids': [_a, _a],
            },
          ),
        ),
        isNull,
      );
      expect(
        TransferRecord.tryParse(_movement(extra: {'origen_ranch_id': 'x'})),
        isNull,
      );
      expect(
        TransferRecord.tryParse(
          _movement(
            extra: {
              'folios_destino': [
                {'animal_id': _a, 'folio': 'CON ESPACIO'},
              ],
            },
          ),
        ),
        isNull,
      );
      expect(
        TransferRecord.tryParse(_movement(extra: {'expires_at': 'mañana'})),
        isNull,
      );
    });

    test('versiones de la propuesta: exactamente los animales, una vez', () {
      final ok = TransferRecord.tryParse(
        _movement(
          extra: {
            'versiones_origen': [
              {'animal_id': _b, 'version': 7},
              {'animal_id': _a, 'version': 5},
            ],
          },
        ),
      )!;
      expect(ok.proposedVersions!.map((v) => v.version), [7, 5]);

      final missing = TransferRecord.tryParse(
        _movement(
          extra: {
            'versiones_origen': [
              {'animal_id': _a, 'version': 5},
            ],
          },
        ),
      )!;
      expect(missing.proposedVersions, isNull);
    });

    test('avisos ilegibles impiden reconocerlos', () {
      final ok = TransferRecord.tryParse(
        _movement(
          status: 'PENDING_ACCEPTANCE',
          extra: {
            'advertencias': [
              {
                'alerta_id': _alert,
                'version': 2,
                'mensaje': ' Retiro vigente ',
                'animal_id': _a,
              },
            ],
          },
        ),
      )!;
      expect(ok.alertsUnreadable, isFalse);
      expect(ok.alerts!.single.message, 'Retiro vigente');

      final broken = TransferRecord.tryParse(
        _movement(
          extra: {
            'advertencias': [
              {'mensaje': 'sin identificador'},
            ],
          },
        ),
      )!;
      expect(broken.alertsUnreadable, isTrue);
      expect(broken.alerts, isNull);
    });

    test('folios de origen compartidos solo para animales del lote', () {
      final record = TransferRecord.tryParse(
        _movement(
          extra: {
            'animales': [
              {'animal_id': _a, 'folio': 'OV-010'},
              {
                'animal_id': '00000000-0000-4000-8000-0000000000ff',
                'folio': 'AJENO',
              },
            ],
          },
        ),
      )!;
      expect(record.animalLabels, {_a: 'OV-010'});
    });
  });

  group('escrituras', () {
    test('la aceptación produce el cuerpo del ejemplo 1.6.14.D', () {
      final acceptance = TransferAcceptance(
        id: _transfer,
        baseVersion: 2,
        folios: const [
          TransferFolio(animalId: _a, folio: 'DEST-001'),
          TransferFolio(animalId: _b, folio: 'DEST-002'),
        ],
        deliveryDate: const CalendarDate(2026, 11, 17),
        acknowledged: const [],
        versions: const [
          TransferAnimalVersion(animalId: _a, version: 5),
          TransferAnimalVersion(animalId: _b, version: 7),
        ],
      );
      expect(
        acceptance.toJson(operationId: '00000000-0000-4000-8000-00000000006f'),
        {
          'operation_id': '00000000-0000-4000-8000-00000000006f',
          'base_version': 2,
          'folios_destino': [
            {'animal_id': _a, 'folio': 'DEST-001'},
            {'animal_id': _b, 'folio': 'DEST-002'},
          ],
          'fecha_entrega': '2026-11-17',
          'alertas_reconocidas': <Object?>[],
          'versiones_origen': [
            {'animal_id': _a, 'version': 5},
            {'animal_id': _b, 'version': 7},
          ],
        },
      );
    });

    test('el borrador es el tipo Traslado, sin precio', () {
      final draft = TransferDraft(
        destinationRanchId: _destination,
        deliveryDate: const CalendarDate(2026, 12, 3),
        reason: '  Venta acordada con el vecino  ',
        versions: const [TransferAnimalVersion(animalId: _a, version: 5)],
      );
      final json = draft.toJson(operationId: 'op');
      expect(json, {
        'operation_id': 'op',
        'animal_ids': [_a],
        'destino_ranch_id': _destination,
        'fecha_entrega': '2026-12-03',
        'motivo': 'Venta acordada con el vecino',
        'versiones_origen': [
          {'animal_id': _a, 'version': 5},
        ],
      });
      expect(json.containsKey('precio_mxn'), isFalse);
    });

    test('cada escritura se guarda y se relee igual', () {
      final writes = <TransferWrite>[
        TransferDraft(
          destinationRanchId: _destination,
          deliveryDate: const CalendarDate(2026, 12, 3),
          reason: 'Venta acordada con el vecino',
          versions: const [TransferAnimalVersion(animalId: _a, version: 5)],
        ),
        TransferConfirmation(
          id: _transfer,
          baseVersion: 1,
          versions: const [TransferAnimalVersion(animalId: _a, version: 5)],
          acknowledged: const [TransferAlert(id: _alert, version: 2)],
        ),
        TransferCancellation(
          id: _transfer,
          baseVersion: 2,
          reason: 'El comprador ya no vendrá',
        ),
        TransferAcceptance(
          id: _transfer,
          baseVersion: 2,
          folios: const [TransferFolio(animalId: _a, folio: '007')],
          deliveryDate: const CalendarDate(2026, 11, 17),
          acknowledged: const [],
          versions: const [TransferAnimalVersion(animalId: _a, version: 5)],
        ),
        TransferRejection(
          id: _transfer,
          baseVersion: 2,
          reason: 'No tenemos corral disponible',
        ),
      ];
      for (final write in writes) {
        final again = TransferWrite.fromStorage(write.toStorage())!;
        expect(again.runtimeType, write.runtimeType);
        expect(again.toJson(operationId: 'x'), write.toJson(operationId: 'x'));
      }
      expect(TransferWrite.fromStorage({'kind': 'otra'}), isNull);
      expect(
        TransferWrite.fromStorage({
          'kind': 'cancel',
          'transfer_id': _transfer,
          'base_version': 2,
          'motivo': 'corto',
        }),
        isNull,
      );
    });
  });

  test('folios de destino: obligatorios, con formato y sin repetirse', () {
    final problems = destinationFolioProblems({
      'a': '',
      'b': 'CON ESPACIO',
      'c': 'dest-1',
      'd': ' DEST-1 ',
      'e': '0007',
    });
    expect(problems.keys, containsAll(['a', 'b', 'c', 'd']));
    expect(problems.containsKey('e'), isFalse);
    expect(problems['c'], contains('otro animal'));
  });
}
