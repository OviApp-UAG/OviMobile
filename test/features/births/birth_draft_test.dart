import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/births/birth_draft.dart';

const testRanchToday = '2026-11-21';
const scope = (accountId: 'account', ranchId: 'ranch');
const mother = (scope: scope, id: 'mother', label: 'Madre 001');
const pregnancy = (
  scope: scope,
  id: 'pregnancy',
  motherId: 'mother',
  label: 'Gestación 001',
  fatherId: 'sire-a',
  fatherLabel: 'Semental A',
  certainty: PaternityCertainty.documented,
);

BirthDraft fixture({String Function()? newReference}) =>
    BirthDraft(
        scope: scope,
        responsibleId: scope.accountId,
        newReference: newReference,
      )
      ..changeOrigin(mother, pregnancy)
      ..date = '2026-11-19';

void main() {
  test('fecha efectiva usa el día del rancho y conserva el borrador', () {
    final draft = fixture()..growTo(1);
    final child = draft.offspring.single..folio = '0001';
    draft.date = testRanchToday;
    expect(draft.errors(ranchToday: testRanchToday), isEmpty);
    draft.date = '2026-11-22';
    expect(
      draft.errors(ranchToday: testRanchToday),
      contains('La fecha de un parto ocurrido no puede ser futura.'),
    );
    for (final date in ['2026-02-30', '21/11/2026']) {
      draft.date = date;
      expect(
        draft.errors(ranchToday: testRanchToday),
        contains('Indica una fecha válida (AAAA-MM-DD).'),
      );
    }
    draft.date = testRanchToday;
    for (final day in [null, '2026-02-30']) {
      expect(
        draft.errors(ranchToday: day),
        contains('No se pudo determinar el día actual del rancho.'),
      );
    }
    draft
      ..changeOrigin(mother, null)
      ..date = '2024-02-29';
    expect(
      draft.errors(ranchToday: testRanchToday),
      containsAll([
        'Indica el motivo del registro histórico.',
        'Justifica la ausencia de gestación.',
      ]),
    );
    draft
      ..historicalReason = 'Registro previo documentado'
      ..noPregnancyReason = 'Sin gestación registrada';
    expect(draft.errors(ranchToday: testRanchToday), isEmpty);
    expect(draft.offspring.single, same(child));
    expect(child.folio, '0001');
  });
  test('límite técnico antes de emitir referencias o modificar el borrador', () {
    var issued = 0;
    final draft =
        fixture(
            newReference: () {
              issued++;
              return '00000000-0000-4000-8000-${issued.toString().padLeft(12, '0')}';
            },
          )
          ..extraConfirmed = true
          ..extraReason = 'Cantidad observada'
          ..growTo(1);
    final first = draft.offspring.single..folio = '0001';
    for (final count in [BirthDraft.previewLimit + 1, 1000000000]) {
      expect(() => draft.growTo(count), throwsRangeError);
      expect(issued, 1);
      expect(draft.offspring.single, same(first));
      expect(first.folio, '0001');
    }
    draft.growTo(BirthDraft.previewLimit);
    expect(issued, BirthDraft.previewLimit);
    expect(draft.total, BirthDraft.previewLimit);
  });

  test(
    'el folio auxiliar conserva su tipo y confirma el valor normalizado',
    () {
      final draft = fixture()..growTo(2);
      final [child, other] = draft.offspring;
      child
        ..condition = BirthCondition.stillborn
        ..folio = '001'
        ..confirmAuxiliaryFolio(true);
      expect(child.folioKind, FolioKind.ordinary);
      expect(child.auxiliaryConfirmed, isFalse);
      child
        ..folio = ''
        ..proposeAuxiliaryFolio();
      final proposed = child.folio;
      child.folio = ' ${proposed.toLowerCase()} ';
      expect(
        draft.validateOffspring()[child.clientRef],
        contains('Confirma el folio auxiliar.'),
      );
      child.confirmAuxiliaryFolio(true);
      child.folio = proposed.toUpperCase();
      expect(child.auxiliaryConfirmed, isTrue);
      other.folio = proposed;
      expect(
        draft.validateOffspring()[child.clientRef],
        contains('El folio está repetido en el borrador.'),
      );
      child.folio = 'AUX-CAMBIADO';
      expect(child.auxiliaryConfirmed, isFalse);
      child
        ..confirmAuxiliaryFolio(true)
        ..condition = BirthCondition.live;
      expect(
        draft.validateOffspring()[child.clientRef],
        contains('El folio auxiliar corresponde a un mortinato.'),
      );
      child.useOrdinaryFolio();
      expect(child.folioKind, FolioKind.ordinary);
      expect(child.folio, isEmpty);
    },
  );

  test('cambiar madre sin gestación elimina los motivos ligados al origen', () {
    final draft = fixture()
      ..changeOrigin(mother, null)
      ..growTo(1)
      ..historicalReason = 'Registro previo de A'
      ..noPregnancyReason = 'Sin datos de A';
    final child = draft.offspring.single
      ..folio = '0001'
      ..weight = '2.75'
      ..unknownReason = 'Padre desconocido de A';
    draft.changeOrigin((scope: scope, id: 'b', label: 'Madre B'), null);
    expect(
      draft.errors(ranchToday: testRanchToday),
      containsAll([
        'Indica el motivo del registro histórico.',
        'Justifica la ausencia de gestación.',
      ]),
    );
    expect(draft.offspring.single, same(child));
    expect(
      (child.folio, child.weight, child.unknownReason),
      ('0001', '2.75', ''),
    );
  });

  test('cancelar la ficha intermedia conserva datos y referencias', () {
    final draft = fixture()..growTo(3);
    final [first, middle, last] = draft.offspring;
    first.folio = '001';
    last.folio = '003';
    draft.cancel(middle.clientRef);
    expect(draft.total, 2);
    expect(draft.offspring.map((c) => (c.clientRef, c.folio)), [
      (first.clientRef, '001'),
      (last.clientRef, '003'),
    ]);
    draft.growTo(1);
    expect(draft.total, 2);
    draft.growTo(3);
    expect(
      draft.offspring.last.clientRef,
      isNot(isIn([first.clientRef, middle.clientRef, last.clientRef])),
    );
    for (final child in draft.offspring) {
      draft.cancel(child.clientRef);
    }
    expect(
      draft.errors(ranchToday: testRanchToday),
      contains('Agrega al menos una ficha.'),
    );
  });

  test('una referencia cancelada no se puede reutilizar', () {
    final draft = fixture(
      newReference: () => '00000000-0000-4000-8000-000000000001',
    )..growTo(1);
    draft.cancel(draft.offspring.single.clientRef);
    expect(() => draft.growTo(1), throwsStateError);
    expect(draft.total, 0);
  });

  test('más de diez exige confirmación y motivo', () {
    final draft = fixture();
    expect(() => draft.growTo(11), throwsStateError);
    draft.extraConfirmed = true;
    expect(() => draft.growTo(11), throwsStateError);
    draft.extraReason = 'Cantidad observada directamente';
    draft.growTo(11);
    expect(draft.total, 11);
    expect(draft.errors(ranchToday: testRanchToday), isEmpty);
    draft.cancel(draft.offspring.last.clientRef);
    expect(draft.extraConfirmed, isFalse);
  });

  test(
    'folio, condición, paternidad provisional y peso se validan por ficha',
    () {
      final draft = fixture()..growTo(2);
      final [first, second] = draft.offspring;
      first
        ..folio = ' 00Ab-1 '
        ..condition = BirthCondition.live
        ..sex = OffspringSex.undetermined
        ..undeterminedSexReason = 'No se pudo identificar'
        ..missingWeightReason = 'No se dispuso de báscula'
        ..breed = 'PELIBUEY'
        ..color = 'BLANCO';
      second
        ..folio = '00ab-1'
        ..condition = BirthCondition.stillborn
        ..paternity = PaternityType.unknown
        ..weight = '0';
      expect(first.trimmedFolio, '00Ab-1');
      expect(first.weightKg, isNull);
      expect(first.missing, containsAll(['Sexo', 'Peso al nacimiento']));
      expect(second.weightKg, 0);
      expect(draft.live, 1);
      expect(draft.stillborn, 1);
      expect(
        draft.validateOffspring()[first.clientRef],
        contains('El folio está repetido en el borrador.'),
      );
      expect(
        draft.validateOffspring()[second.clientRef],
        containsAll([
          'El folio está repetido en el borrador.',
          'Justifica la filiación desconocida.',
          'Indica un peso de 0.01 a 9999.99 kg con hasta dos decimales.',
        ]),
      );
      second
        ..folio = ''
        ..proposeAuxiliaryFolio()
        ..unknownReason = 'No se conoce al padre';
      expect(
        draft.validateOffspring()[second.clientRef],
        isNot(contains('Justifica la filiación desconocida.')),
      );
      expect(
        draft.validateOffspring()[second.clientRef],
        contains('Confirma el folio auxiliar.'),
      );
      expect(draft.validateOffspring()[first.clientRef], isEmpty);
    },
  );

  test('gestación ajena, histórico y formatos de fecha y hora', () {
    final draft = fixture();
    for (final other in [
      (
        scope: scope,
        id: 'other',
        motherId: 'other',
        label: '',
        fatherId: null,
        fatherLabel: null,
        certainty: null,
      ),
      (
        scope: (accountId: 'account', ranchId: 'other'),
        id: 'other',
        motherId: 'mother',
        label: '',
        fatherId: null,
        fatherLabel: null,
        certainty: null,
      ),
    ]) {
      draft.changeOrigin(mother, other);
      expect(
        draft.errors(ranchToday: testRanchToday),
        contains(
          'La gestación debe pertenecer a la madre y al rancho activos.',
        ),
      );
    }
    draft
      ..changeOrigin(mother, null)
      ..date = '2026-02-30'
      ..time = '08:30:00';
    expect(
      draft.errors(ranchToday: testRanchToday),
      containsAll([
        'Indica una fecha válida (AAAA-MM-DD).',
        'Indica la hora con zona (HH:MM:SS±HH:MM o con Z).',
        'Indica el motivo del registro histórico.',
        'Justifica la ausencia de gestación.',
      ]),
    );
  });
}
