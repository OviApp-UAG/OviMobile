import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/weights/weight_capture.dart';
import 'package:ovimobile/weights/weight_rules.dart';

import '../support/storage_fakes.dart';

WeightRecord record(String id, DateTime date, double kg) => WeightRecord(
  id: id,
  date: date,
  kg: kg,
  responsibleName: 'Persona Ficticia',
);

void main() {
  group('parseWeightKg', () {
    test('acepta punto o coma y hasta 2 decimales', () {
      expect((parseWeightKg('41') as ValidWeight).kg, 41);
      expect((parseWeightKg('41.5') as ValidWeight).kg, 41.5);
      expect((parseWeightKg(' 41,55 ') as ValidWeight).kg, 41.55);
    });

    test('rechaza vacío, 3 decimales, letras, cero y fuera de rango', () {
      for (final text in ['', '41.555', '4l', '0', '0.00', '10000', '-3']) {
        expect(parseWeightKg(text), isA<InvalidWeight>(), reason: text);
      }
      expect((parseWeightKg('0.01') as ValidWeight).kg, 0.01);
      expect((parseWeightKg('9999.99') as ValidWeight).kg, 9999.99);
    });
  });

  group('selectMilestone', () {
    final birth = DateTime(2026, 1, 1);

    test('60 días elige la más cercana dentro de ±7', () {
      final records = [
        record('a', DateTime(2026, 2, 24), 15), // día 54, fuera
        record('b', DateTime(2026, 3, 5), 18), // día 63, distancia 3
        record('c', DateTime(2026, 2, 28), 17), // día 58, distancia 2
      ];
      final s = selectMilestone(
        records,
        WeightMilestone.day60,
        birthDate: birth,
      );
      s as MilestoneFound;
      expect(s.record.id, 'c');
      expect(s.distanceDays, 2);
      expect(s.targetDate, DateTime.utc(2026, 3, 2));
    });

    test('empate de distancia elige la más temprana', () {
      final records = [
        record('tarde', DateTime(2026, 3, 4), 18),
        record('temprano', DateTime(2026, 2, 28), 17),
      ];
      final s = selectMilestone(
        records,
        WeightMilestone.day60,
        birthDate: birth,
      );
      expect((s as MilestoneFound).record.id, 'temprano');
    });

    test('120 y 150 usan ±15 días', () {
      final target120 = birth.add(const Duration(days: 120));
      final records = [
        record('x', target120.add(const Duration(days: 15)), 30),
      ];
      expect(
        selectMilestone(records, WeightMilestone.day120, birthDate: birth),
        isA<MilestoneFound>(),
      );
      final far = [record('y', target120.add(const Duration(days: 16)), 30)];
      expect(
        selectMilestone(far, WeightMilestone.day120, birthDate: birth),
        isA<MilestoneMissing>(),
      );
    });

    test('sin medición no inventa ni interpola', () {
      final s = selectMilestone(
        [
          record('a', DateTime(2026, 1, 10), 6),
          record('b', DateTime(2026, 6, 1), 35),
        ],
        WeightMilestone.day60,
        birthDate: birth,
      );
      expect(s, isA<MilestoneMissing>());
    });

    test('sin fecha de nacimiento exacta no calcula hitos por días', () {
      expect(
        selectMilestone([
          record('a', DateTime(2026, 3, 2), 18),
        ], WeightMilestone.day60),
        isA<MilestoneNeedsBirthDate>(),
      );
    });

    test('nacimiento y destete usan la medición marcada', () {
      final records = [
        WeightRecord(
          id: 'n',
          date: birth,
          kg: 3.2,
          responsibleName: 'Persona Ficticia',
          milestone: WeightMilestone.birth,
        ),
      ];
      expect(
        (selectMilestone(
          records,
          WeightMilestone.birth,
        ) as MilestoneFound).record.id,
        'n',
      );
      expect(
        selectMilestone(records, WeightMilestone.weaning),
        isA<MilestoneMissing>(),
      );
    });
  });

  group('cola de pesos', () {
    late FakePhone phone;
    late LocalStore store;

    setUp(() async {
      phone = await FakePhone.create();
      store = await phone.factory().open('cuenta-ficticia-1');
    });

    tearDown(() async {
      await store.close();
      await phone.dispose();
    });

    test(
      'el peso queda en la cola como WEIGHT_CREATE sin versión base',
      () async {
        final id = await enqueueWeight(
          store.queue,
          WeightDraft(
            animalId: 'animal-ficticio-1',
            date: DateTime(2026, 11, 18),
            kg: 41.5,
            responsibleId: 'persona-ficticia-1',
            milestone: WeightMilestone.day60,
          ),
          ranchId: 'rancho-ficticio-1',
          deviceId: 'dispositivo-ficticio-1',
        );
        final op = await store.queue.find('rancho-ficticio-1', id);
        expect(op!.kind, 'WEIGHT_CREATE');
        expect(op.state, OperationState.onDevice);
        expect(op.resourceId, 'animal-ficticio-1');
        expect(op.baseVersion, isNull);
        expect(op.effectiveDate, '2026-11-18');
        expect(op.payload, {
          'fecha_efectiva': '2026-11-18',
          'responsable_id': 'persona-ficticia-1',
          'peso_kg': 41.5,
          'hito': 'DIA_60',
        });
      },
    );

    test('newUuidV4 genera UUID v4 distintos', () {
      final a = newUuidV4();
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(a),
        isTrue,
      );
      expect(newUuidV4(), isNot(a));
    });
  });
}
