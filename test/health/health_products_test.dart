import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/health/health_product.dart';
import 'package:ovimobile/health/health_products_page.dart';

/// Servicio en memoria con productos ficticios.
final class FakeProductService implements HealthProductService {
  FakeProductService(this.products);

  final List<HealthProduct> products;
  bool offline = false;
  final List<String> calls = [];

  @override
  Future<ProductResult<List<HealthProduct>>> list() async =>
      offline ? const ProductOffline() : ProductOk(List.of(products));

  @override
  Future<ProductResult<HealthProduct>> create(ProductInput input) async {
    calls.add('create:${input.toJson()}');
    if (offline) return const ProductOffline();
    final p = HealthProduct(
      id: 'p${products.length + 1}',
      version: 1,
      name: input.name.trim(),
      type: input.type!,
      unit: input.unit!,
    );
    products.add(p);
    return ProductOk(p);
  }

  @override
  Future<ProductResult<HealthProduct>> update(
    HealthProduct current,
    ProductInput input,
  ) async {
    calls.add('update:${current.id}');
    final next = HealthProduct(
      id: current.id,
      version: current.version + 1,
      name: input.name.trim(),
      type: input.type!,
      unit: input.unit!,
      concentration: input.concentration.trim().isEmpty
          ? null
          : input.concentration.trim(),
    );
    products[products.indexWhere((p) => p.id == current.id)] = next;
    return ProductOk(next);
  }

  @override
  Future<ProductResult<HealthProduct>> setActive(
    HealthProduct current, {
    required bool active,
  }) async {
    calls.add('active:${current.id}:$active');
    final next = HealthProduct(
      id: current.id,
      version: current.version + 1,
      name: current.name,
      type: current.type,
      unit: current.unit,
      active: active,
    );
    products[products.indexWhere((p) => p.id == current.id)] = next;
    return ProductOk(next);
  }
}

const vacuna = HealthProduct(
  id: 'p1',
  version: 1,
  name: 'Vacuna Ficticia',
  type: ProductType.vaccine,
  unit: 'mL',
);

Future<FakeProductService> pumpPage(
  WidgetTester tester, {
  bool canManage = true,
  bool offline = false,
}) async {
  final service = FakeProductService([vacuna])..offline = offline;
  await tester.binding.setSurfaceSize(const Size(420, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOviTheme(),
      home: HealthProductsPage(service: service, canManage: canManage),
    ),
  );
  await tester.pumpAndSettle();
  return service;
}

void main() {
  group('validateProduct', () {
    test('exige nombre, tipo y unidad del catálogo', () {
      final errors = validateProduct(
        const ProductInput(name: '  ', type: null, unit: 'ml'),
      );
      expect(errors.keys, containsAll(['nombre', 'tipo', 'unidad']));
    });

    test('opcionales vacíos no se envían', () {
      const input = ProductInput(
        name: ' Vacuna ',
        type: ProductType.vaccine,
        unit: 'mL',
        concentration: '200 mg/mL',
      );
      expect(validateProduct(input), isEmpty);
      expect(input.toJson(), {
        'nombre': 'Vacuna',
        'tipo': 'VACUNA',
        'unidad': 'mL',
        'concentracion': '200 mg/mL',
      });
    });
  });

  testWidgets('sin permiso solo consulta', (tester) async {
    await pumpPage(tester, canManage: false);
    expect(find.text('Vacuna Ficticia · v1'), findsOneWidget);
    expect(find.text('Agregar producto'), findsNothing);
    expect(find.byType(PopupMenuButton<String>), findsNothing);
  });

  testWidgets('agregar exige datos mínimos y luego guarda', (tester) async {
    final service = await pumpPage(tester);
    await tester.tap(find.text('Agregar producto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(find.text('Escribe el nombre del producto.'), findsOneWidget);
    expect(find.text('Elige la unidad de dosis.'), findsOneWidget);
    expect(service.calls, isEmpty);

    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre'),
      'Desparasitante Ficticio',
    );
    await tester.tap(find.widgetWithText(InputDecorator, 'Tipo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desparasitante').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(InputDecorator, 'Unidad de dosis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('mg').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(find.text('Desparasitante Ficticio · v1'), findsOneWidget);
    expect(find.text('Producto agregado.'), findsOneWidget);
  });

  testWidgets('editar avisa la versión nueva y conserva la anterior', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.byTooltip('Opciones de Vacuna Ficticia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    expect(find.text('Se guardará como versión 2.'), findsOneWidget);
    expect(
      find.text('Las aplicaciones anteriores conservan la versión 1.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Concentración'),
      '2 mL/dosis',
    );
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(find.text('Vacuna Ficticia · v2'), findsOneWidget);
    expect(find.text('Guardado como versión 2.'), findsOneWidget);
  });

  testWidgets('desactivar pide confirmación y oculta el producto', (
    tester,
  ) async {
    final service = await pumpPage(tester);
    await tester.tap(find.byTooltip('Opciones de Vacuna Ficticia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desactivar'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Las aplicaciones anteriores no cambian'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Desactivar'));
    await tester.pumpAndSettle();

    expect(service.calls, ['active:p1:false']);
    expect(find.text('Vacuna Ficticia · v2'), findsNothing);
    await tester.tap(find.text('Mostrar inactivos'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Inactivo'), findsOneWidget);
  });

  testWidgets('sin conexión explica que el catálogo es en línea', (
    tester,
  ) async {
    await pumpPage(tester, offline: true);
    expect(find.textContaining('se administra en línea'), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);
  });
}
