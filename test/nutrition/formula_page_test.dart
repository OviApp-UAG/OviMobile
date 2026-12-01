import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/nutrition/formula_page.dart';

import 'nutrition_fixtures.dart';

Future<void> pumpPage(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(420, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOviTheme(),
      home: const FormulaPage(ingredients: allIngredients, profile: qaProfile),
    ),
  );
}

Future<void> pick(WidgetTester tester, String field, String option) async {
  await tester.tap(find.widgetWithText(InputDecorator, field).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Future<void> fillFormula(
  WidgetTester tester,
  List<(String, String)> parts,
) async {
  for (var i = 0; i < parts.length; i++) {
    if (i > 0) {
      await tester.tap(find.text('Agregar ingrediente'));
      await tester.pump();
    }
    await pick(tester, 'Ingrediente ${i + 1}', parts[i].$1);
    await tester.enterText(find.byType(TextField).at(i), parts[i].$2);
    await tester.pump();
  }
}

void main() {
  testWidgets('muestra que es un borrador local y no una dieta aprobada', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.text('Cálculo local en borrador'), findsOneWidget);
    expect(find.textContaining('Ejemplo sintético'), findsOneWidget);
  });

  testWidgets('60 % + 50 % muestra 110 % y no deja evaluar', (tester) async {
    await pumpPage(tester);
    await fillFormula(tester, [
      ('Ingrediente A · v1 · sintético', '60'),
      ('Ingrediente B · v1 · sintético', '50'),
    ]);
    expect(find.textContaining('Suma: 110 %'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Evaluar fórmula'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('F-AB cumple y muestra costo; acepta coma decimal', (
    tester,
  ) async {
    await pumpPage(tester);
    await fillFormula(tester, [
      ('Ingrediente A · v1 · sintético', '60,0'),
      ('Ingrediente B · v1 · sintético', '40'),
    ]);
    expect(
      find.text('Suma: 100 % · Base: alimento tal como se ofrece'),
      findsOneWidget,
    );
    await tester.tap(find.text('Evaluar fórmula'));
    await tester.pumpAndSettle();

    expect(find.text('Cumple los límites del perfil'), findsOneWidget);
    expect(find.text('7.60 MXN/kg'), findsOneWidget);
    expect(find.textContaining('Proteína: 140 g/kg MS'), findsOneWidget);
  });

  testWidgets('F-NA muestra No evaluable y energía desconocida', (
    tester,
  ) async {
    await pumpPage(tester);
    await fillFormula(tester, [
      ('Ingrediente A · v1 · sintético', '60'),
      ('Ingrediente B · v2 · sintético', '40'),
    ]);
    await tester.tap(find.text('Evaluar fórmula'));
    await tester.pumpAndSettle();
    expect(find.text('No evaluable'), findsOneWidget);
    expect(find.textContaining('Energía: Desconocido'), findsOneWidget);
  });

  testWidgets('comparar B por C muestra la diferencia de −0.80', (
    tester,
  ) async {
    await pumpPage(tester);
    await fillFormula(tester, [
      ('Ingrediente A · v1 · sintético', '60'),
      ('Ingrediente B · v1 · sintético', '40'),
    ]);
    await tester.tap(find.text('Evaluar fórmula'));
    await tester.pumpAndSettle();

    await pick(tester, 'Cambiar', 'Ingrediente B · v1 · sintético');
    await pick(tester, 'Por', 'Ingrediente C · v1 · sintético');
    await tester.tap(find.text('Comparar'));
    await tester.pumpAndSettle();

    expect(find.text('Diferencia de costo: −0.80 MXN/kg'), findsOneWidget);
    expect(
      find.text('La fórmula actual se conserva sin cambios.'),
      findsOneWidget,
    );
  });
}
