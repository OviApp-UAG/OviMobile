import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/indicators/indicator_models.dart';

Map<String, Object?> _valid({Map<String, Object?> changes = const {}}) => {
  'code': 'pregnancy_rate',
  'name': 'Preñez por campaña',
  'cohort': 'Campaña 2026',
  'period': '2026-01-01/2026-01-10',
  'fecha_corte': '2026-08-15',
  'formula': '100 × gestaciones confirmadas / hembras expuestas',
  'numerator': 8,
  'denominator': 10,
  'value': 80.0,
  'unit': '%',
  'version': 3,
  'is_provisional': true,
  'quality': 'PARTIAL',
  'missing_count': 2,
  'missing_details': ['Hembra QA-C-009: sin diagnóstico registrado'],
  'snapshot': {'id': 'snapshot-3', 'version': 2},
  ...changes,
};

void main() {
  test('lee cohorte, periodo, corte, fórmula, versiones y faltantes', () {
    final indicator = RanchIndicator.tryParse(_valid());

    expect(indicator, isNotNull);
    expect(indicator!.cohort, 'Campaña 2026');
    expect(indicator.period, '2026-01-01/2026-01-10');
    expect(indicator.cutoffDate, DateTime(2026, 8, 15));
    expect(indicator.numerator, 8);
    expect(indicator.denominator, 10);
    expect(indicator.value, 80.0);
    expect(indicator.version, 3);
    expect(indicator.snapshotVersion, 2);
    expect(indicator.missingCount, 2);
    expect(indicator.missingDetails, hasLength(1));
    expect(indicator.isProvisional, isTrue);
  });

  test('denominador cero exige resultado nulo', () {
    expect(
      RanchIndicator.tryParse(
        _valid(changes: {'denominator': 0, 'value': null}),
      )!.hasNoBase,
      isTrue,
    );
    expect(
      RanchIndicator.tryParse(_valid(changes: {'denominator': 0, 'value': 0})),
      isNull,
    );
  });

  test('un seguimiento declarado abierto también es provisional', () {
    final json = _valid(changes: {'is_provisional': null, 'status': 'OPEN'});
    expect(RanchIndicator.tryParse(json)?.isProvisional, isTrue);
  });

  test('rechaza faltantes incoherentes o valores no finitos', () {
    expect(
      RanchIndicator.tryParse(_valid(changes: {'missing_count': -1})),
      isNull,
    );
    expect(
      RanchIndicator.tryParse(_valid(changes: {'numerator': double.nan})),
      isNull,
    );
  });
}
