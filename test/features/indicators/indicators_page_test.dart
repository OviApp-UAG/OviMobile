import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/indicators/indicator_models.dart';
import 'package:ovimobile/features/indicators/indicator_service.dart';

import '../../support/animal_fakes.dart';
import '../../support/fixtures.dart';

class _IndicatorService implements IndicatorService {
  _IndicatorService(this.indicators);
  final List<RanchIndicator> indicators;
  final ranchIds = <String>[];

  @override
  Future<IndicatorListResult> loadIndicators({required String ranchId}) async {
    ranchIds.add(ranchId);
    return IndicatorListLoaded(indicators);
  }
}

RanchIndicator _indicator({
  required String code,
  required String name,
  required num numerator,
  required num denominator,
  required num? value,
  bool provisional = false,
  int missingCount = 0,
  List<String> missing = const [],
  String unit = '%',
}) => RanchIndicator(
  code: code,
  name: name,
  cohort: 'Campaña QA 2026',
  period: '2026-01-01/2026-09-01',
  cutoffDate: DateTime(2026, 8, 15),
  formula: '100 × numerador / denominador',
  numerator: numerator,
  denominator: denominator,
  value: value,
  unit: unit,
  version: 2,
  isProvisional: provisional,
  quality: 'PARTIAL',
  missingCount: missingCount,
  missingDetails: missing,
);

Future<void> _open(WidgetTester tester) async {
  final shortcut = find.widgetWithText(OutlinedButton, 'Consultar indicadores');
  await tester.ensureVisible(shortcut);
  await tester.tap(shortcut);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('denominador cero no muestra porcentaje y explica la base', (
    tester,
  ) async {
    final session = animalSession();
    addTearDown(session.dispose);
    final service = _IndicatorService([
      _indicator(
        code: 'pregnancy_rate',
        name: 'Preñez por campaña',
        numerator: 0,
        denominator: 0,
        value: null,
      ),
    ]);
    await pumpOviApp(tester, session: session, indicatorService: service);
    await _open(tester);

    expect(
      find.textContaining('Sin base evaluable · Denominador 0'),
      findsOneWidget,
    );
    expect(find.text('Numerador: 0'), findsOneWidget);
    expect(find.text('Denominador: 0'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('seguimiento abierto lleva etiqueta visible Provisional', (
    tester,
  ) async {
    final session = animalSession();
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      indicatorService: _IndicatorService([
        _indicator(
          code: 'weaning_rate',
          name: 'Tasa de destete por cohorte',
          numerator: 0,
          denominator: 10,
          value: 0,
          provisional: true,
        ),
      ]),
    );
    await _open(tester);

    expect(find.text('Provisional'), findsOneWidget);
    expect(find.textContaining('Fecha de corte: 2026-08-15'), findsOneWidget);
  });

  testWidgets('oculta por completo indicadores económicos sin finance.view', (
    tester,
  ) async {
    final session = animalSession(permissions: const {'animal.read'});
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      indicatorService: _IndicatorService([
        _indicator(
          code: 'SALDO_CAJA_PERIODO',
          name: 'Saldo de caja del periodo',
          numerator: 5300,
          denominator: 1,
          value: 5300,
          unit: 'MXN',
        ),
        _indicator(
          code: 'INVENTARIO_VIVO_CORTE',
          name: 'Inventario vivo al corte',
          numerator: 110,
          denominator: 1,
          value: 110,
          unit: 'animales',
        ),
      ]),
    );
    await _open(tester);

    expect(find.text('Saldo de caja del periodo'), findsNothing);
    expect(find.textContaining('5300'), findsNothing);
    expect(find.text('Inventario vivo al corte'), findsOneWidget);
  });

  testWidgets(
    'casos sin diagnóstico no se etiquetan como diagnóstico clínico',
    (tester) async {
      final session = animalSession();
      addTearDown(session.dispose);
      await pumpOviApp(
        tester,
        session: session,
        indicatorService: _IndicatorService([
          _indicator(
            code: 'pregnancy_rate',
            name: 'Preñez por campaña',
            numerator: 8,
            denominator: 10,
            value: 80,
            missingCount: 2,
            missing: ['2 hembras: sin diagnóstico registrado'],
          ),
        ]),
      );
      await _open(tester);

      expect(find.textContaining('Sin diagnóstico registrado'), findsWidgets);
      final rendered = tester
          .widgetList<Text>(find.byType(Text))
          .map((e) => e.data ?? '')
          .join(' ');
      expect(rendered.toLowerCase(), isNot(contains('infertilidad')));
      expect(rendered.toLowerCase(), isNot(contains('infértil')));
    },
  );
}
