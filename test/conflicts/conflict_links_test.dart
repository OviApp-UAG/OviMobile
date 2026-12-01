// MOB-023: enlace durable entre un conflicto y la intención que lo resuelve.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/conflicts/conflict_links.dart';

import '../support/conflict_fakes.dart';
import '../support/pending_intent_fakes.dart';

ConflictLink link({
  String intentId = 'intencion-ficticia-1',
  int baseVersion = 5,
  String? operationId,
}) => ConflictLink(
  intentId: intentId,
  kind: 'WEIGHT_CREATE',
  baseVersion: baseVersion,
  decidedAt: DateTime.utc(2026, 11, 20, 9),
  operationId: operationId,
);

void main() {
  late MemoryPendingIntentStore store;
  late ConflictLinks links;

  setUp(() {
    store = MemoryPendingIntentStore();
    links = ConflictLinks(store);
  });

  test('guarda y recupera un enlace tras «reiniciar»', () async {
    await links.put(conflictAccount, conflictRanch, 'operacion-1', link());
    await links.put(
      conflictAccount,
      conflictRanch,
      'operacion-1',
      link().copyWith(operationId: 'resolucion-1', baseVersion: 6),
    );

    final restored = await ConflictLinks(store)
        .read(conflictAccount, conflictRanch);

    final found = restored['operacion-1']!;
    expect(found.intentId, 'intencion-ficticia-1');
    expect(found.kind, 'WEIGHT_CREATE');
    expect(found.baseVersion, 6);
    expect(found.decidedAt, DateTime.utc(2026, 11, 20, 9));
    expect(found.operationId, 'resolucion-1');
  });

  test('separa por cuenta y por rancho', () async {
    await links.put(conflictAccount, conflictRanch, 'operacion-1', link());
    await links.put(conflictAccount, otherRanch, 'operacion-2', link());
    await links.put(
      'cuenta-ficticia-otra',
      conflictRanch,
      'operacion-3',
      link(),
    );

    expect((await links.read(conflictAccount, conflictRanch)).keys, [
      'operacion-1',
    ]);
    expect((await links.read(conflictAccount, otherRanch)).keys, [
      'operacion-2',
    ]);
    expect((await links.read('cuenta-ficticia-otra', conflictRanch)).keys, [
      'operacion-3',
    ]);
    expect(await links.read('cuenta-ficticia-otra', otherRanch), isEmpty);
    // Una entrada por cuenta, y el identificador de cuenta no aparece.
    expect(store.entries.keys, hasLength(2));
    expect(store.entries.keys.join(), isNot(contains('ficticia')));
  });

  test('escrituras seguidas no se pisan', () async {
    await Future.wait([
      for (var i = 0; i < 6; i++)
        links.put(
          conflictAccount,
          conflictRanch,
          'operacion-$i',
          link(intentId: 'intencion-$i'),
        ),
    ]);

    final all = await links.read(conflictAccount, conflictRanch);
    expect(all.keys, [for (var i = 0; i < 6; i++) 'operacion-$i']);
  });

  test('retirar un enlace no toca los demás', () async {
    await links.put(conflictAccount, conflictRanch, 'operacion-1', link());
    await links.put(conflictAccount, conflictRanch, 'operacion-2', link());

    await links.remove(conflictAccount, conflictRanch, 'operacion-1');

    expect((await links.read(conflictAccount, conflictRanch)).keys, [
      'operacion-2',
    ]);
  });

  test('no guarda contenido de capturas: solo identificadores, tipo, '
      'versión y fecha', () async {
    await links.put(
      conflictAccount,
      conflictRanch,
      'operacion-1',
      link(operationId: 'resolucion-1'),
    );

    final stored =
        jsonDecode(store.entries.values.single) as Map<String, Object?>;
    final saved =
        ((stored['ranches']! as Map)[conflictRanch] as Map)['operacion-1']
            as Map;
    expect(saved.keys.toSet(), {
      'intent_id',
      'kind',
      'base_version',
      'decided_at',
      'operation_id',
    });
  });

  test('una entrada ilegible no se interpreta ni se sobrescribe', () async {
    await links.put(conflictAccount, conflictRanch, 'operacion-1', link());
    final key = store.entries.keys.single;
    for (final broken in [
      '{ilegible',
      '[]',
      '{"v":99,"ranches":{}}',
      '{"v":1,"ranches":{"$conflictRanch":{"operacion-1":{"kind":"X"}}}}',
      '{"v":1,"ranches":{"$conflictRanch":[]}}',
    ]) {
      store.entries[key] = broken;

      await expectLater(
        links.read(conflictAccount, conflictRanch),
        throwsA(isA<ConflictLinksUnavailable>()),
      );
      await expectLater(
        links.put(conflictAccount, conflictRanch, 'operacion-2', link()),
        throwsA(isA<ConflictLinksUnavailable>()),
      );
      expect(store.entries[key], broken);
    }
  });

  test(
    'un fallo del almacén se informa y no rompe la siguiente escritura',
    () async {
      store.failReads = true;
      await expectLater(
        links.read(conflictAccount, conflictRanch),
        throwsA(isA<ConflictLinksUnavailable>()),
      );
      store
        ..failReads = false
        ..failWrites = true;
      await expectLater(
        links.put(conflictAccount, conflictRanch, 'operacion-1', link()),
        throwsA(isA<ConflictLinksUnavailable>()),
      );
      store.failWrites = false;

      await links.put(conflictAccount, conflictRanch, 'operacion-1', link());

      expect((await links.read(conflictAccount, conflictRanch)).keys, [
        'operacion-1',
      ]);
    },
  );
}
