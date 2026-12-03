import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/weights/weight_capture.dart';
import 'package:ovimobile/weights/weight_page.dart';
import 'package:ovimobile/weights/weight_rules.dart';

const persona = WeightResponsible('persona-ficticia-1', 'Persona Ficticia');

final birth = DateTime(2026, 1, 1);

final existing = [
  WeightRecord(
    id: 'p1',
    date: DateTime(2026, 2, 28),
    kg: 17.4,
    responsibleName: 'Persona Ficticia',
  ),
];

Future<List<WeightDraft>> pumpPage(
  WidgetTester tester, {
  bool canCorrect = false,
  DateTime? birthDate,
  Future<CorrectionOutcome> Function(WeightRecord, double, String)? onCorrect,
  bool failSave = false,
}) async {
  final saved = <WeightDraft>[];
  await tester.binding.setSurfaceSize(const Size(420, 2000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOviTheme(),
      home: WeightPage(
        animalId: 'animal-ficticio-1',
        folio: 'F-001',
        birthDate: birthDate,
        records: existing,
        responsibles: const [persona],
        canCorrect: canCorrect,
        onCorrect: onCorrect,
        today: () => DateTime(2026, 11, 19),
        onSave: (draft) async {
          if (failSave) throw StateError('sin espacio (simulado)');
          saved.add(draft);
        },
      ),
    ),
  );
  return saved;
}

void main() {
  testWidgets('formulario de peso precede a los hitos', (tester) async {
    await pumpPage(tester);
    expect(
      tester.getTopLeft(find.text('Registrar peso')).dy,
      lessThan(tester.getTopLeft(find.text('Hitos')).dy),
    );
  });

  testWidgets('muestra el hito con su fecha y distancia', (tester) async {
    await pumpPage(tester, birthDate: birth);
    expect(
      find.text('17.40 kg · 2026-02-28 · a 2 días del hito'),
      findsOneWidget,
    );
    expect(find.textContaining('Sin medición entre'), findsNWidgets(2));
  });

  testWidgets('sin nacimiento exacto avisa en vez de calcular', (tester) async {
    await pumpPage(tester);
    expect(
      find.text('No se calcula: falta la fecha de nacimiento exacta'),
      findsNWidgets(3),
    );
  });

  testWidgets('rechaza 3 decimales y no guarda', (tester) async {
    final saved = await pumpPage(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Peso'), '41.555');
    await tester.tap(find.text('Guardar peso'));
    await tester.pump();
    expect(find.textContaining('hasta 2 decimales'), findsOneWidget);
    expect(saved, isEmpty);
  });

  testWidgets('guarda en el teléfono y lo marca sin enviar', (tester) async {
    final saved = await pumpPage(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Peso'), '41,5');
    await tester.tap(find.text('Guardar peso'));
    await tester.pumpAndSettle();

    expect(saved.single.kg, 41.5);
    expect(saved.single.responsibleId, 'persona-ficticia-1');
    expect(saved.single.date, DateTime(2026, 11, 19));
    expect(find.text('41.50 kg'), findsOneWidget);
    expect(find.textContaining('En el teléfono, sin enviar'), findsOneWidget);
    expect(
      find.textContaining('Se enviará cuando haya conexión'),
      findsOneWidget,
    );
  });

  testWidgets('si falla guardar, la captura sigue en pantalla', (tester) async {
    await pumpPage(tester, failSave: true);
    await tester.enterText(find.widgetWithText(TextField, 'Peso'), '41.5');
    await tester.tap(find.text('Guardar peso'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tu captura sigue en pantalla'), findsOneWidget);
    expect(find.text('41.5'), findsOneWidget);
  });

  testWidgets('sin permiso no aparece Corregir', (tester) async {
    await pumpPage(tester);
    expect(find.text('Corregir'), findsNothing);
  });

  testWidgets('corregir conserva el valor anterior en el historial', (
    tester,
  ) async {
    await pumpPage(
      tester,
      canCorrect: true,
      onCorrect: (record, kg, reason) async => CorrectionOutcome.applied,
    );
    await tester.tap(find.text('Corregir'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Peso correcto'),
      '18.4',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Motivo'),
      'Báscula mal calibrada',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Corregir'));
    await tester.pumpAndSettle();

    expect(find.text('18.40 kg'), findsOneWidget);
    expect(
      find.textContaining('Corregido (versión 2). Antes: 17.40 kg'),
      findsOneWidget,
    );
  });

  testWidgets('corregir sin conexión lo explica y no cambia nada', (
    tester,
  ) async {
    await pumpPage(
      tester,
      canCorrect: true,
      onCorrect: (record, kg, reason) async => CorrectionOutcome.noConnection,
    );
    await tester.tap(find.text('Corregir'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motivo'), 'Error');
    await tester.tap(find.widgetWithText(FilledButton, 'Corregir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Corregir necesita conexión'), findsOneWidget);
    expect(find.text('17.40 kg'), findsOneWidget);
  });
}
