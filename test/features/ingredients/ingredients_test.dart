import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/ingredients/ingredient_pages.dart';
import 'package:ovimobile/features/ingredients/ingredients.dart';

/// Ingrediente B de D4-NUT: v1 completa y v2 con energía desconocida.
final _b1 = IngredientVersion(
  id: 'ingrediente-b',
  version: 1,
  name: 'Ingrediente B',
  purchaseUnit: 'kg',
  kgPerUnit: 1,
  priceMxnKg: 10,
  dryMatter: 0.9,
  analysis: const [
    NutrientValue(code: 'PROTEINA', value: 200, unit: 'g/kg', base: 'DM'),
    NutrientValue(code: 'ENERGIA', value: 12, unit: 'MJ/kg', base: 'DM'),
  ],
  sourceDate: DateTime(2026, 11, 1),
  source: 'Ejemplo sintético del SRS §6.3',
  status: IngredientStatus.validated,
  validatedBy: 'vet-1',
);

final _b2 = IngredientVersion(
  id: 'ingrediente-b',
  version: 2,
  name: 'Ingrediente B',
  purchaseUnit: 'kg',
  kgPerUnit: 1,
  analysis: const [
    NutrientValue(code: 'PROTEINA', value: 200, unit: 'g/kg', base: 'DM'),
  ],
  dryMatter: 0.9,
  sourceDate: DateTime(2026, 11, 20),
  source: 'Variante incompleta',
  status: IngredientStatus.draft,
);

Widget _app(Widget home) => MaterialApp(theme: buildOviTheme(), home: home);

void main() {
  test('vacío es desconocido, no cero', () {
    expect(parseOptional(''), isNull);
    expect(parseOptional('  '), isNull);
    expect(parseOptional('0'), 0);
    expect(parseOptional('7,6'), 7.6);
    final json = IngredientDraft(
      name: 'Rastrojo',
      purchaseUnit: 'paca',
      kgPerUnit: 20,
      sourceDate: DateTime(2026, 11, 1),
      source: 'Proveedor',
    ).toJson();
    expect(json['precio_mxn_kg_tco'], isNull);
    expect(json['fraccion_ms'], isNull);
    expect(json['analisis'], isNull);
    expect(json.containsKey('motivo'), isFalse);
  });

  testWidgets('las versiones muestran faltantes como Desconocido', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        IngredientVersionsPage(
          versions: [_b1, _b2],
          permissions: const {nutritionManagePermission},
          isProfessional: false,
          onNewVersion: (_) async {},
          onValidate: (_) async {},
        ),
      ),
    );
    expect(find.text('Versión 2 · Borrador · vigente'), findsOneWidget);
    expect(find.text('Versión 1 · Validado'), findsOneWidget);
    expect(find.text('Precio fresco: Desconocido'), findsOneWidget);
    expect(find.text(r'Precio fresco: $10.00 MXN/kg'), findsOneWidget);
    expect(find.text('ENERGIA: 12.0 MJ/kg (materia seca)'), findsOneWidget);
    expect(find.text('Validado por profesional. No se edita.'), findsOneWidget);
    expect(find.text('Validar análisis'), findsNothing);
    expect(find.text('Nueva versión'), findsOneWidget);
  });

  testWidgets('solo el profesional con permiso valida un borrador completo', (
    tester,
  ) async {
    final validated = <int>[];
    await tester.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        IngredientVersionsPage(
          versions: [_b1, _b2],
          permissions: const {nutritionValidatePermission},
          isProfessional: true,
          onNewVersion: (_) async {},
          onValidate: (v) async => validated.add(v.version),
        ),
      ),
    );
    expect(find.text('Nueva versión'), findsNothing);
    expect(find.text('Solo consulta.'), findsOneWidget);
    await tester.tap(find.text('Validar análisis'));
    expect(validated, [2]);
  });

  testWidgets('alta con campos vacíos manda null y no cero', (tester) async {
    final sent = <IngredientDraft>[];
    await tester.binding.setSurfaceSize(const Size(420, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        IngredientFormPage(
          today: () => DateTime(2026, 11, 29),
          onSubmit: (d) async => sent.add(d),
        ),
      ),
    );
    final save = find.widgetWithText(FilledButton, 'Guardar borrador');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre'),
      'Rastrojo',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Unidad de compra (por ejemplo, costal)'),
      'paca',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Kg por unidad'),
      '20',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Fuente (laboratorio, proveedor, tabla)'),
      'Proveedor local',
    );
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final json = sent.single.toJson();
    expect(json['precio_mxn_kg_tco'], isNull);
    expect(json['fraccion_ms'], isNull);
    expect(json['analisis'], isNull);
    expect(json['fecha_fuente'], '2026-11-29');
    expect(find.text('Guardado como borrador.'), findsOneWidget);
  });

  testWidgets('nueva versión exige motivo y conserva el análisis base', (
    tester,
  ) async {
    final sent = <IngredientDraft>[];
    await tester.binding.setSurfaceSize(const Size(420, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        IngredientFormPage(
          base: _b1,
          today: () => DateTime(2026, 11, 29),
          onSubmit: (d) async => sent.add(d),
        ),
      ),
    );
    final save = find.widgetWithText(FilledButton, 'Guardar borrador');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(find.text('Escribe el motivo de la versión nueva.'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'MXN por kg tal como se ofrece'),
      '11,50',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Motivo de la versión nueva'),
      'Subió el precio',
    );
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final json = sent.single.toJson();
    expect(json['precio_mxn_kg_tco'], 11.5);
    expect(json['motivo'], 'Subió el precio');
    expect((json['analisis']! as List).length, 2);
  });

  testWidgets('un nutriente incompleto no deja guardar', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        IngredientFormPage(
          base: _b2,
          today: () => DateTime(2026, 11, 29),
          onSubmit: (_) async {},
        ),
      ),
    );
    await tester.tap(find.text('Agregar nutriente'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('nutriente-1')),
      'ENERGIA',
    );
    await tester.pumpAndSettle();
    expect(find.text('Completa cada nutriente o quítalo.'), findsOneWidget);
  });
}
