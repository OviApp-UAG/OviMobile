import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/genealogy/genealogy.dart';
import 'package:ovimobile/genealogy/genealogy_page.dart';

/// Respuesta ficticia: madre y abuela materna en el rancho, padre externo,
/// abuelo materno presunto y de otro rancho.
final Map<String, Object?> sample = {
  'nodos': [
    {'id': 'madre', 'folio': 'H-010', 'accesible': true},
    {'id': 'abuela', 'folio': 'H-001', 'nombre': 'Ficticia', 'accesible': true},
    {'id': 'abuelo', 'folio': 'M-77', 'accesible': false},
    {
      'id': 'padre',
      'accesible': false,
      'externo': {'emisor': 'Asociación Ficticia', 'folio': 'EXT-9'},
    },
  ],
  'vinculos': [
    {
      'hijo_id': 'cria',
      'rol': 'MADRE',
      'progenitor_id': 'madre',
      'certeza': 'CONFIRMED',
    },
    {
      'hijo_id': 'cria',
      'rol': 'PADRE',
      'progenitor_id': 'padre',
      'certeza': 'EXTERNAL',
    },
    {
      'hijo_id': 'madre',
      'rol': 'MADRE',
      'progenitor_id': 'abuela',
      'certeza': 'CONFIRMED',
    },
    {
      'hijo_id': 'madre',
      'rol': 'PADRE',
      'progenitor_id': 'abuelo',
      'certeza': 'PRESUMED',
    },
  ],
};

void main() {
  test(
    'respeta la raíz canónica, el rol y la referencia externa de OviAPI',
    () {
      final tree = buildPedigree('alias', {
        'animal_id': 'canonica',
        'requested_animal_id': 'alias',
        'nodos': [
          {'id': 'madre', 'folio': 'H-123', 'accesible': true},
        ],
        'vinculos': [
          {
            'hijo_id': 'canonica',
            'rol': 'MOTHER',
            'tipo': 'INTERNAL',
            'certeza': 'DECLARED',
            'progenitor_id': 'madre',
          },
          {
            'hijo_id': 'canonica',
            'rol': 'FATHER',
            'tipo': 'EXTERNAL',
            'certeza': 'DOCUMENTED',
            'progenitor_id': null,
            'referencia_externa': {'folio': 'EX-2', 'emisor': 'Registro'},
          },
        ],
      });
      final [mom, dad] = tree.generation(1);
      expect(tree.rootId, 'canonica');
      expect(mom.folio, 'H-123');
      expect(mom.certainty, ParentCertainty.declared);
      expect(dad.certainty, ParentCertainty.external);
      expect(dad.externalFolio, 'EX-2');
      expect(dad.accessible, isFalse);
    },
  );

  group('buildPedigree', () {
    test('siempre devuelve 2 + 4 + 8 posiciones', () {
      final p = buildPedigree('cria', sample);
      expect(p.generation(1).length, 2);
      expect(p.generation(2).length, 4);
      expect(p.generation(3).length, 8);
    });

    test('distingue confirmado, presunto, externo y desconocido', () {
      final p = buildPedigree('cria', sample);
      AncestorNode at(String path) => p.nodes.firstWhere((n) => n.path == path);
      expect(at('M').certainty, ParentCertainty.confirmed);
      expect(at('P').certainty, ParentCertainty.external);
      expect(at('P').externalFolio, 'EXT-9');
      expect(at('MP').certainty, ParentCertainty.presumed);
      expect(at('MP').accessible, isFalse);
      expect(at('PM').certainty, ParentCertainty.unknown);
      expect(at('MMM').certainty, ParentCertainty.unknown);
    });

    test('dos desconocidos no comparten identidad', () {
      final p = buildPedigree('cria', const {'nodos': [], 'vinculos': []});
      expect(p.nodes.every((n) => n.animalId == null), isTrue);
      expect(p.nodes.map((n) => n.path).toSet().length, 14);
    });

    test('un ciclo en la respuesta se corta y se marca', () {
      final p = buildPedigree('cria', {
        'nodos': [
          {'id': 'madre', 'folio': 'H-1', 'accesible': true},
        ],
        'vinculos': [
          {
            'hijo_id': 'cria',
            'rol': 'MADRE',
            'progenitor_id': 'madre',
            'certeza': 'CONFIRMED',
          },
          {
            'hijo_id': 'madre',
            'rol': 'MADRE',
            'progenitor_id': 'cria',
            'certeza': 'CONFIRMED',
          },
        ],
      });
      final mm = p.nodes.firstWhere((n) => n.path == 'MM');
      expect(mm.cycle, isTrue);
      expect(mm.animalId, isNull);
      expect(p.hasCycle, isTrue);
    });

    test('un código de certeza nuevo no se muestra como confirmado', () {
      expect(ParentCertainty.fromCode('ALGO_NUEVO'), ParentCertainty.unknown);
    });
  });

  test('relationLabel nombra cada posición', () {
    expect(relationLabel('M'), 'Madre');
    expect(relationLabel('PP'), 'Abuelo paterno');
    expect(relationLabel('MM'), 'Abuela materna');
    expect(relationLabel('MMP'), 'Bisabuelo · padre de la abuela materna');
    expect(relationLabel('PPM'), 'Bisabuela · madre del abuelo paterno');
  });

  group('GenealogyPage', () {
    Future<List<String>> pumpPage(
      WidgetTester tester,
      Future<GenealogyResult> Function() load,
    ) async {
      final opened = <String>[];
      await tester.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildOviTheme(),
          home: GenealogyPage(
            folio: 'C-100',
            load: load,
            onOpenAnimal: opened.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return opened;
    }

    testWidgets('muestra las tres generaciones sin certificar', (tester) async {
      await pumpPage(
        tester,
        () async => GenealogyLoaded(buildPedigree('cria', sample)),
      );
      expect(find.text('Padres'), findsOneWidget);
      expect(find.text('Bisabuelos'), findsOneWidget);
      expect(find.textContaining('No certifica parentesco'), findsOneWidget);
      expect(find.text('Madre: H-010'), findsOneWidget);
      expect(find.text('Padre: Folio externo EXT-9'), findsOneWidget);
      expect(
        find.textContaining('Emisor: Asociación Ficticia'),
        findsOneWidget,
      );
      expect(find.textContaining('Desconocido'), findsWidgets);
    });

    testWidgets('solo abre ancestros accesibles', (tester) async {
      final opened = await pumpPage(
        tester,
        () async => GenealogyLoaded(buildPedigree('cria', sample)),
      );
      await tester.tap(find.text('Madre: H-010'));
      await tester.tap(find.text('Abuelo materno: M-77'));
      await tester.pump();
      expect(opened, ['madre']);
      expect(find.textContaining('De otro rancho'), findsNWidgets(2));
    });

    testWidgets('comprado sin padres es válido', (tester) async {
      await pumpPage(
        tester,
        () async => GenealogyLoaded(buildPedigree('cria', const {})),
      );
      expect(find.text('Padres desconocidos.'), findsOneWidget);
    });

    testWidgets('sin conexión ofrece reintentar', (tester) async {
      var calls = 0;
      await pumpPage(tester, () async {
        calls++;
        return const GenealogyOffline();
      });
      expect(find.text('Sin conexión.'), findsOneWidget);
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(calls, 2);
    });
  });
}
