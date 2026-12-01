// Bitácora durable de envíos sin acuse guardado (ADR-005: consultar el acuse
// antes de reenviar, también tras un cierre de la app a media entrega).
// Almacén en memoria; cuentas, ranchos y operaciones ficticios.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';
import 'package:ovimobile/sync/sync_ledger.dart';

import '../support/pending_intent_fakes.dart';

const _account = 'cuenta-ficticia-1';
const _otherAccount = 'cuenta-ficticia-2';
const _ranchA = 'rancho-ficticio-1';
const _ranchB = 'rancho-ficticio-2';
const _opA1 = '019b0c00-0000-4000-8000-0000000000c1';
const _opA2 = '019b0c00-0000-4000-8000-0000000000c2';
const _opB1 = '019b0c00-0000-4000-8000-0000000000c3';
final _t0 = DateTime.utc(2026, 11, 17, 18);

String _entryOf(String account) =>
    pendingIntentEntry(kind: syncLedgerKind, accountId: account);

Future<SyncLedger> _open(
  MemoryPendingIntentStore store, {
  String account = _account,
  DateTime? now,
}) => SyncLedger.open(store, account, now: now ?? _t0);

void main() {
  late MemoryPendingIntentStore store;

  setUp(() => store = MemoryPendingIntentStore());

  group('markSent', () {
    test('anota fase sent y cuenta envíos 1, 2, 3', () async {
      final ledger = await _open(store);
      expect(ledger.of(_opA1), isNull);
      for (var i = 1; i <= 3; i++) {
        await ledger.markSent(
          _opA1,
          _ranchA,
          at: _t0.add(Duration(minutes: i)),
        );
        final attempt = ledger.of(_opA1)!;
        expect(attempt.phase, SyncAttemptPhase.sent);
        expect(attempt.attempts, i);
        expect(attempt.ranchId, _ranchA);
        expect(attempt.lastAt, _t0.add(Duration(minutes: i)));
        expect(attempt.statusCode, isNull);
        expect(attempt.errorCode, isNull);
      }
      expect(store.writes, hasLength(3));
    });

    test('se guarda: al reabrir con el mismo almacén se lee igual', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      await ledger.markSent(_opA1, _ranchA, at: _t0.add(_minute));
      await ledger.markSent(_opB1, _ranchB, at: _t0.add(_minute * 2));

      // «Cierre de la app»: otra instancia sobre el mismo almacén.
      final reopened = await _open(
        store,
        now: _t0.add(const Duration(days: 1)),
      );
      final a1 = reopened.of(_opA1)!;
      expect(a1.phase, SyncAttemptPhase.sent);
      expect(a1.attempts, 2);
      expect(a1.ranchId, _ranchA);
      expect(a1.lastAt, _t0.add(_minute));
      expect(a1.lastAt.isUtc, isTrue);
      final b1 = reopened.of(_opB1)!;
      expect(b1.attempts, 1);
      expect(b1.ranchId, _ranchB);
      expect(reopened.coversDoubt(_t0), isFalse);
    });

    test('un instante en hora local se guarda en UTC', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0.toLocal());
      expect(ledger.of(_opA1)!.lastAt, _t0);
      expect(ledger.of(_opA1)!.lastAt.isUtc, isTrue);
      final reopened = await _open(store);
      expect(reopened.of(_opA1)!.lastAt, _t0);
    });
  });

  group('markRefused', () {
    test('guarda estado HTTP y código y conserva los envíos', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      await ledger.markSent(_opA1, _ranchA, at: _t0.add(_minute));
      await ledger.markRefused(
        _opA1,
        _ranchA,
        at: _t0.add(_minute * 2),
        statusCode: 400,
        errorCode: 'VALIDATION_ERROR',
      );
      final attempt = ledger.of(_opA1)!;
      expect(attempt.phase, SyncAttemptPhase.refused);
      expect(attempt.attempts, 2);
      expect(attempt.statusCode, 400);
      expect(attempt.errorCode, 'VALIDATION_ERROR');
      expect(attempt.lastAt, _t0.add(_minute * 2));

      final reopened = await _open(store);
      final stored = reopened.of(_opA1)!;
      expect(stored.phase, SyncAttemptPhase.refused);
      expect(stored.attempts, 2);
      expect(stored.statusCode, 400);
      expect(stored.errorCode, 'VALIDATION_ERROR');
    });

    test('sin envío previo anotado cuenta uno', () async {
      final ledger = await _open(store);
      await ledger.markRefused(
        _opA1,
        _ranchA,
        at: _t0,
        statusCode: 403,
        errorCode: 'PERMISSION_DENIED',
      );
      expect(ledger.of(_opA1)!.attempts, 1);
    });

    test('un envío después de un rechazo vuelve a sent y suma', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      await ledger.markRefused(
        _opA1,
        _ranchA,
        at: _t0,
        statusCode: 404,
        errorCode: 'NOT_FOUND',
      );
      await ledger.markSent(_opA1, _ranchA, at: _t0.add(_minute));
      final attempt = ledger.of(_opA1)!;
      expect(attempt.phase, SyncAttemptPhase.sent);
      expect(attempt.attempts, 2);
      expect(attempt.statusCode, isNull);
      expect(attempt.errorCode, isNull);
    });
  });

  group('clear', () {
    test(
      'retira la anotación y borra la entrada si no queda ninguna',
      () async {
        final ledger = await _open(store);
        await ledger.markSent(_opA1, _ranchA, at: _t0);
        expect(store.entries.containsKey(_entryOf(_account)), isTrue);
        await ledger.clear(_opA1);
        expect(ledger.of(_opA1), isNull);
        expect(store.entries.containsKey(_entryOf(_account)), isFalse);
        final reopened = await _open(store);
        expect(reopened.of(_opA1), isNull);
      },
    );

    test('si quedan otras anotaciones, la entrada sigue con ellas', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      await ledger.markSent(_opA2, _ranchA, at: _t0);
      await ledger.clear(_opA1);
      final reopened = await _open(store);
      expect(reopened.of(_opA1), isNull);
      expect(reopened.of(_opA2), isNotNull);
    });

    test('clear de algo inexistente no toca el almacén', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      final writes = store.writes.length;
      final saved = Map.of(store.entries);
      store
        ..failWrites = true
        ..failDeletes = true;
      await ledger.clear(_opB1);
      expect(store.writes, hasLength(writes));
      expect(store.entries, saved);
      expect(ledger.of(_opA1), isNotNull);
    });
  });

  group('operationsOf y prune', () {
    Future<SyncLedger> twoRanches() async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      await ledger.markSent(_opA2, _ranchA, at: _t0);
      await ledger.markSent(_opB1, _ranchB, at: _t0);
      return ledger;
    }

    test('operationsOf solo devuelve las del rancho indicado', () async {
      final ledger = await twoRanches();
      expect(ledger.operationsOf(_ranchA).toSet(), {_opA1, _opA2});
      expect(ledger.operationsOf(_ranchB).toList(), [_opB1]);
      expect(ledger.operationsOf('rancho-ajeno'), isEmpty);
    });

    test('prune retira lo que no está en keep, solo del rancho', () async {
      final ledger = await twoRanches();
      // _opB1 no está en keep, pero es de otro rancho: no se toca.
      await ledger.prune(_ranchA, {_opA1});
      expect(ledger.of(_opA1), isNotNull);
      expect(ledger.of(_opA2), isNull);
      expect(ledger.of(_opB1), isNotNull);
      final reopened = await _open(store);
      expect(reopened.operationsOf(_ranchA).toList(), [_opA1]);
      expect(reopened.operationsOf(_ranchB).toList(), [_opB1]);
    });

    test('prune con keep vacío vacía solo ese rancho', () async {
      final ledger = await twoRanches();
      await ledger.prune(_ranchB, {});
      expect(ledger.operationsOf(_ranchB), isEmpty);
      expect(ledger.operationsOf(_ranchA).toSet(), {_opA1, _opA2});
    });

    test('prune sin nada que retirar no escribe', () async {
      final ledger = await twoRanches();
      final writes = store.writes.length;
      store
        ..failWrites = true
        ..failDeletes = true;
      await ledger.prune(_ranchA, {_opA1, _opA2});
      await ledger.prune('rancho-ajeno', {});
      expect(store.writes, hasLength(writes));
    });
  });

  group('cuentas', () {
    test('cada cuenta usa su propia entrada', () async {
      final first = await _open(store);
      await first.markSent(_opA1, _ranchA, at: _t0);
      final second = await _open(store, account: _otherAccount);
      expect(second.of(_opA1), isNull);
      expect(second.operationsOf(_ranchA), isEmpty);
      await second.markSent(_opB1, _ranchB, at: _t0);

      expect(_entryOf(_account), isNot(_entryOf(_otherAccount)));
      expect(store.entries.keys.toSet(), {
        _entryOf(_account),
        _entryOf(_otherAccount),
      });
      final again = await _open(store);
      expect(again.of(_opA1), isNotNull);
      expect(again.of(_opB1), isNull);
    });

    test('el nombre de la entrada no contiene la cuenta en claro', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      final entry = store.entries.keys.single;
      expect(entry, isNot(contains(_account)));
      expect(entry, isNot(contains('cuenta')));
      expect(entry, contains(syncLedgerKind));
      expect(store.entries[entry], isNot(contains(_account)));
    });
  });

  group('contenido guardado ilegible', () {
    final unreadable = <String, String>{
      'texto que no es JSON': 'esto no es json {',
      'JSON que no es objeto': '[1, 2, 3]',
      'versión desconocida': jsonEncode({'v': 2, 'ops': <String, Object?>{}}),
      'sin versión': jsonEncode({'ops': <String, Object?>{}}),
      'ops que no es objeto': jsonEncode({'v': 1, 'ops': <Object?>[]}),
      'doubt_before ilegible': jsonEncode({
        'v': 1,
        'doubt_before': 'ayer',
        'ops': <String, Object?>{},
      }),
      'anotación sin rancho': _withOp({
        'phase': 'SENT',
        'attempts': 1,
        'last': '2026-11-17T17:00:00.000Z',
      }),
      'anotación con rancho vacío': _withOp({
        'ranch': '',
        'phase': 'SENT',
        'attempts': 1,
        'last': '2026-11-17T17:00:00.000Z',
      }),
      'anotación con fase desconocida': _withOp({
        'ranch': _ranchA,
        'phase': 'SENDING',
        'attempts': 1,
        'last': '2026-11-17T17:00:00.000Z',
      }),
      'anotación con cero envíos': _withOp({
        'ranch': _ranchA,
        'phase': 'SENT',
        'attempts': 0,
        'last': '2026-11-17T17:00:00.000Z',
      }),
      'anotación con instante ilegible': _withOp({
        'ranch': _ranchA,
        'phase': 'SENT',
        'attempts': 1,
        'last': 'ayer',
      }),
      'anotación con estado HTTP de texto': _withOp({
        'ranch': _ranchA,
        'phase': 'REFUSED',
        'attempts': 1,
        'last': '2026-11-17T17:00:00.000Z',
        'status': '400',
      }),
      'anotación que no es objeto': jsonEncode({
        'v': 1,
        'ops': {_opA1: 'SENT'},
      }),
    };

    for (final MapEntry(key: name, value: text) in unreadable.entries) {
      test('$name → bitácora nueva con todo lo anterior en duda', () async {
        store.entries[_entryOf(_account)] = text;
        final ledger = await _open(store);
        expect(ledger.of(_opA1), isNull);
        expect(ledger.operationsOf(_ranchA), isEmpty);
        expect(ledger.coversDoubt(_t0.subtract(const Duration(days: 3))), true);
        expect(ledger.coversDoubt(_t0), isTrue);
        expect(ledger.coversDoubt(_t0.add(_second)), isFalse);
        expect(ledger.coversDoubt(null), isTrue);
      });
    }

    test('la marca de duda persiste al reabrir con otro now', () async {
      store.entries[_entryOf(_account)] = 'esto no es json {';
      await _open(store);
      final saved = jsonDecode(store.entries[_entryOf(_account)]!) as Map;
      expect(saved['v'], 1);
      expect(DateTime.parse(saved['doubt_before'] as String), _t0);

      final later = _t0.add(const Duration(days: 2));
      final reopened = await _open(store, now: later);
      expect(reopened.coversDoubt(_t0), isTrue);
      expect(reopened.coversDoubt(_t0.add(_second)), isFalse);
      expect(reopened.coversDoubt(later), isFalse);
      expect(reopened.coversDoubt(null), isTrue);
    });

    test(
      'la marca de duda sobrevive a retirar todas las anotaciones',
      () async {
        store.entries[_entryOf(_account)] = 'esto no es json {';
        final ledger = await _open(store);
        await ledger.markSent(_opA1, _ranchA, at: _t0.add(_minute));
        await ledger.clear(_opA1);
        expect(store.entries.containsKey(_entryOf(_account)), isTrue);
        final reopened = await _open(
          store,
          now: _t0.add(const Duration(days: 1)),
        );
        expect(reopened.coversDoubt(_t0), isTrue);
        expect(reopened.of(_opA1), isNull);
      },
    );

    test('now en hora local se guarda como el mismo instante UTC', () async {
      store.entries[_entryOf(_account)] = 'esto no es json {';
      final ledger = await _open(store, now: _t0.toLocal());
      expect(ledger.coversDoubt(_t0), isTrue);
      expect(ledger.coversDoubt(_t0.add(_second)), isFalse);
      expect(ledger.coversDoubt(_t0.toLocal()), isTrue);
    });

    test('si no se puede guardar la bitácora nueva: no disponible', () async {
      store.entries[_entryOf(_account)] = 'esto no es json {';
      store.failWrites = true;
      await expectLater(_open(store), throwsA(isA<SyncLedgerUnavailable>()));
    });
  });

  group('bitácora normal', () {
    test('coversDoubt siempre es false', () async {
      final ledger = await _open(store);
      expect(ledger.coversDoubt(null), isFalse);
      expect(ledger.coversDoubt(_t0.subtract(const Duration(days: 30))), false);
      expect(ledger.coversDoubt(_t0), isFalse);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      final reopened = await _open(
        store,
        now: _t0.add(const Duration(days: 1)),
      );
      expect(reopened.coversDoubt(null), isFalse);
      expect(reopened.coversDoubt(_t0), isFalse);
    });

    test('abrir sin nada guardado no escribe', () async {
      store
        ..failWrites = true
        ..failDeletes = true;
      final ledger = await _open(store);
      expect(ledger.of(_opA1), isNull);
      expect(store.writes, isEmpty);
    });
  });

  group('fallos del almacén', () {
    test('si falla la lectura → SyncLedgerUnavailable', () async {
      store.failReads = true;
      await expectLater(_open(store), throwsA(isA<SyncLedgerUnavailable>()));
    });

    test('markSent que no se guarda no deja anotación nueva', () async {
      final ledger = await _open(store);
      store.failWrites = true;
      await expectLater(
        ledger.markSent(_opA1, _ranchA, at: _t0),
        throwsA(isA<SyncLedgerUnavailable>()),
      );
      expect(ledger.of(_opA1), isNull);
      expect(ledger.operationsOf(_ranchA), isEmpty);
      expect(store.entries, isEmpty);
    });

    test('markSent que no se guarda conserva la anotación anterior', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      final saved = Map.of(store.entries);
      store.failWrites = true;
      await expectLater(
        ledger.markSent(_opA1, _ranchA, at: _t0.add(_minute)),
        throwsA(isA<SyncLedgerUnavailable>()),
      );
      final attempt = ledger.of(_opA1)!;
      expect(attempt.attempts, 1);
      expect(attempt.lastAt, _t0);
      expect(store.entries, saved);
    });

    test('markRefused que no se guarda conserva la fase sent', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      store.failWrites = true;
      await expectLater(
        ledger.markRefused(
          _opA1,
          _ranchA,
          at: _t0.add(_minute),
          statusCode: 400,
          errorCode: 'VALIDATION_ERROR',
        ),
        throwsA(isA<SyncLedgerUnavailable>()),
      );
      final attempt = ledger.of(_opA1)!;
      expect(attempt.phase, SyncAttemptPhase.sent);
      expect(attempt.statusCode, isNull);
      expect(attempt.errorCode, isNull);
      expect(attempt.lastAt, _t0);
    });

    test('clear que no se borra conserva la anotación', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      store.failDeletes = true;
      await expectLater(
        ledger.clear(_opA1),
        throwsA(isA<SyncLedgerUnavailable>()),
      );
      expect(ledger.of(_opA1), isNotNull);
      expect(ledger.operationsOf(_ranchA).toList(), [_opA1]);
    });

    test('clear que no se escribe conserva la anotación', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      await ledger.markSent(_opA2, _ranchA, at: _t0);
      store.failWrites = true;
      await expectLater(
        ledger.clear(_opA1),
        throwsA(isA<SyncLedgerUnavailable>()),
      );
      expect(ledger.of(_opA1), isNotNull);
      expect(ledger.of(_opA2), isNotNull);
    });

    test('prune que no se guarda restaura lo retirado', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      await ledger.markSent(_opA2, _ranchA, at: _t0);
      await ledger.markSent(_opB1, _ranchB, at: _t0);
      store.failWrites = true;
      await expectLater(
        ledger.prune(_ranchA, {}),
        throwsA(isA<SyncLedgerUnavailable>()),
      );
      expect(ledger.operationsOf(_ranchA).toSet(), {_opA1, _opA2});
      expect(ledger.of(_opA1)!.attempts, 1);
      expect(ledger.operationsOf(_ranchB).toList(), [_opB1]);

      store.failWrites = false;
      final reopened = await _open(store);
      expect(reopened.operationsOf(_ranchA).toSet(), {_opA1, _opA2});
    });

    test('prune que vacía la bitácora y no puede borrar restaura', () async {
      final ledger = await _open(store);
      await ledger.markSent(_opA1, _ranchA, at: _t0);
      store.failDeletes = true;
      await expectLater(
        ledger.prune(_ranchA, {}),
        throwsA(isA<SyncLedgerUnavailable>()),
      );
      expect(ledger.operationsOf(_ranchA).toList(), [_opA1]);
    });
  });

  test('lo guardado no contiene el contenido de la captura', () async {
    final ledger = await _open(store);
    await ledger.markSent(_opA1, _ranchA, at: _t0);
    await ledger.markRefused(
      _opB1,
      _ranchB,
      at: _t0,
      statusCode: 400,
      errorCode: 'VALIDATION_ERROR',
    );
    final saved =
        jsonDecode(store.entries[_entryOf(_account)]!) as Map<String, Object?>;
    expect(saved.keys.toSet(), {'v', 'ops'});
    final ops = saved['ops']! as Map<String, Object?>;
    expect(ops.keys.toSet(), {_opA1, _opB1});
    expect((ops[_opA1]! as Map).keys.toSet(), {
      'ranch',
      'phase',
      'attempts',
      'last',
    });
    expect(ops[_opB1], {
      'ranch': _ranchB,
      'phase': 'REFUSED',
      'attempts': 1,
      'last': '2026-11-17T18:00:00.000Z',
      'status': 400,
      'code': 'VALIDATION_ERROR',
    });
    for (final value in store.writes) {
      for (final forbidden in ['payload', 'capture_context', 'token']) {
        expect(value, isNot(contains(forbidden)));
      }
    }
  });
}

const _second = Duration(seconds: 1);
const _minute = Duration(minutes: 1);

String _withOp(Map<String, Object?> op) => jsonEncode({
  'v': 1,
  'ops': {_opA1: op},
});
