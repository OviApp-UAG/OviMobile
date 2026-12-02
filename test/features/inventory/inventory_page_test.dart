import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/inventory/inventory.dart';
import 'package:ovimobile/features/inventory/inventory_page.dart';

List<InventoryAnimal> folios(int from, int to, {String? note}) => [
  for (var n = from; n <= to; n++)
    InventoryAnimal(
      id: 'animal-$n',
      folio: 'QA-A-${n.toString().padLeft(3, '0')}',
      note: note,
    ),
];

/// D4-INV al 15/11: 100 + 10 + 5 − 2 − 3 = 110 vivos.
InventorySnapshot d4({
  InventorySource source = InventorySource.online,
  DateTime? copiedAt,
  bool complete = true,
}) {
  final alive = [
    ...folios(1, 100).where(
      (a) =>
          !{'QA-A-010', 'QA-A-020', 'QA-A-021', 'QA-A-022'}.contains(a.folio),
    ),
    ...folios(102, 115),
  ];
  return InventorySnapshot(
    cut: DateTime(2026, 11, 15),
    source: source,
    copiedAt: copiedAt,
    complete: complete,
    groups: {
      InventoryGroup.alive: alive,
      InventoryGroup.provisional: folios(111, 115, note: 'Faltan peso y foto'),
      InventoryGroup.possibleDuplicate: folios(116, 116, note: 'En revisión'),
      InventoryGroup.exited: folios(20, 22, note: 'Donación 12/11'),
      InventoryGroup.dead: [
        ...folios(10, 10, note: 'Muerte 10/11'),
        ...folios(101, 101, note: 'Muerte 10/11'),
      ],
    },
  );
}

Future<List<(DateTime, InventoryFilters)>> pumpPage(
  WidgetTester tester, {
  InventorySnapshot Function()? snapshot,
  bool fail = false,
}) async {
  final calls = <(DateTime, InventoryFilters)>[];
  await tester.binding.setSurfaceSize(const Size(420, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOviTheme(),
      home: InventoryPage(
        ranchName: 'Rancho Ficticio A',
        corrals: const [('corral-1', 'Corral norte')],
        today: () => DateTime(2026, 11, 15),
        load: (cut, filters) async {
          calls.add((cut, filters));
          if (fail) throw StateError('sin red (simulado)');
          return (snapshot ?? d4)();
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  test('los filtros son de igualdad, un valor por dimensión', () {
    const filters = InventoryFilters(sex: 'FEMALE', corralId: 'corral-1');
    expect(filters.toQuery(DateTime(2026, 11, 15)), {
      'fecha_corte': '2026-11-15',
      'sexo': 'FEMALE',
      'corral_id': 'corral-1',
    });
  });

  test('cada conteo es el largo de su lista', () {
    final s = d4();
    expect(s.countOf(InventoryGroup.alive), 110);
    expect(s.countOf(InventoryGroup.dead), 2);
    expect(s.countOf(InventoryGroup.exited), 3);
    expect(s.countOf(InventoryGroup.lost), 0);
  });

  testWidgets('d4: 110 vivos y los demás grupos por separado', (tester) async {
    await pumpPage(tester);
    expect(find.text('Vivos al corte'), findsOneWidget);
    expect(find.text('110'), findsOneWidget);
    expect(find.text('Posibles duplicados (no suman)'), findsOneWidget);
    expect(find.text('Extraviados'), findsOneWidget);
    expect(find.text('Muertos'), findsOneWidget);
    expect(find.text('Salidos'), findsOneWidget);
    expect(find.textContaining('Copia sin conexión'), findsNothing);
  });

  testWidgets('abrir un grupo muestra la lista que respalda el número', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.text('Muertos'));
    await tester.pumpAndSettle();
    expect(find.text('QA-A-010'), findsOneWidget);
    expect(find.text('QA-A-101'), findsOneWidget);
    expect(find.text('Muerte 10/11'), findsNWidgets(2));
  });

  testWidgets('cambiar un filtro vuelve a consultar con ese valor', (
    tester,
  ) async {
    final calls = await pumpPage(tester);
    await tester.tap(find.text('Todos').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hembra').last);
    await tester.pumpAndSettle();
    expect(calls.last.$2.sex, 'FEMALE');
    expect(calls.last.$1, DateTime(2026, 11, 15));
  });

  testWidgets('la copia sin conexión dice su fecha y que no está al día', (
    tester,
  ) async {
    await pumpPage(
      tester,
      snapshot: () => d4(
        source: InventorySource.offlineCopy,
        copiedAt: DateTime(2026, 11, 14, 9, 5),
        complete: false,
      ),
    );
    expect(
      find.text('Copia sin conexión del 14/11/2026 09:05 · parcial'),
      findsOneWidget,
    );
    expect(find.textContaining('no representa el total'), findsOneWidget);
  });

  testWidgets('si falla la carga se puede reintentar', (tester) async {
    final calls = await pumpPage(tester, fail: true);
    expect(find.text('No se pudo cargar el inventario.'), findsOneWidget);
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
  });
}
