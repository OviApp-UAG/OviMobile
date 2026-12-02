// Registro durable del cierre de sesión (MOB-022): qué se guarda, con qué
// nombre y qué pasa cuando el almacén protegido falla.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session_exit/session_exit_ports.dart';
import 'package:ovimobile/session_exit/session_exit_records.dart';

import '../support/session_exit_fakes.dart';

const accountA = 'cuenta-ficticia-a';
const accountB = 'cuenta-ficticia-b';

void main() {
  late MemoryExitStore store;
  late DateTime now;
  late SessionExitRecords records;

  setUp(() {
    store = MemoryExitStore();
    now = DateTime.utc(2026, 12, 1, 12);
    records = SessionExitRecords(store, clock: () => now);
  });

  test('los nombres de las entradas no exponen la cuenta', () {
    final work = SessionExitRecords.workEntry(accountA);
    final removal = SessionExitRecords.removalEntry(accountA);
    expect(work, isNot(contains(accountA)));
    expect(removal, isNot(contains(accountA)));
    expect(work, isNot(SessionExitRecords.workEntry(accountB)));
    expect(SessionExitRecords.workEntry(accountA), work);
    expect(() => SessionExitRecords.workEntry(''), throwsArgumentError);
  });

  test('lo contado decide qué se registra', () {
    expect(RetainedWork.of(const PendingWork(unsent: 1)), RetainedWork.some);
    expect(RetainedWork.of(const PendingWork(drafts: 2)), RetainedWork.some);
    expect(
      RetainedWork.of(const PendingWork(open: 1, complete: false)),
      RetainedWork.some,
    );
    expect(RetainedWork.of(const PendingWork.unknown()), RetainedWork.possible);
    expect(RetainedWork.of(const PendingWork()), isNull);
  });

  test('el registro de trabajo solo guarda estado e instante', () async {
    await records.markWork(accountA, RetainedWork.some);
    final entry = SessionExitRecords.workEntry(accountA);
    final value = jsonDecode(store.entries[entry]!) as Map<String, Object?>;
    expect(value.keys, unorderedEquals(['v', 'state', 'at']));
    expect(value['state'], 'SOME');
    expect(store.entries[entry], isNot(contains(accountA)));

    final snapshot = await records.read();
    expect(snapshot.work, {entry: RetainedWork.some});
    expect(snapshot.logouts, isEmpty);
    expect(snapshot.removals, isEmpty);
  });

  test(
    'sin nada pendiente la entrada se retira; la de otra cuenta no',
    () async {
      await records.markWork(accountA, RetainedWork.some);
      await records.markWork(accountB, RetainedWork.possible);
      await records.markWork(accountA, null);
      expect((await records.read()).work, {
        SessionExitRecords.workEntry(accountB): RetainedWork.possible,
      });
    },
  );

  test('una salida sin conteo no rebaja lo ya registrado', () async {
    await records.markWork(accountA, RetainedWork.some);
    await records.markWork(accountA, RetainedWork.possible, keepStronger: true);
    expect((await records.read()).work.values.single, RetainedWork.some);

    await records.markWork(accountB, RetainedWork.possible, keepStronger: true);
    expect(
      (await records.read()).work[SessionExitRecords.workEntry(accountB)],
      RetainedWork.possible,
    );
  });

  test(
    'una entrada de trabajo ilegible cuenta como «pudo dejar algo»',
    () async {
      store.entries[SessionExitRecords.workEntry(accountA)] = 'no es json';
      expect((await records.read()).work.values.single, RetainedWork.possible);
    },
  );

  test('cada renovación retenida tiene su propia entrada', () async {
    final first = await records.retainLogout('renovacion-ficticia-1');
    final second = await records.retainLogout('renovacion-ficticia-2');
    expect(first, isNot(second));
    final logouts = (await records.read()).logouts;
    expect(logouts.map((logout) => logout.token).toSet(), {
      'renovacion-ficticia-1',
      'renovacion-ficticia-2',
    });
    expect(logouts.every((logout) => logout.since == now), isTrue);

    await records.forget(first);
    expect(
      (await records.read()).logouts.single.token,
      'renovacion-ficticia-2',
    );
  });

  test(
    'guardar una entrada con el almacén ilegible no pisa las demás',
    () async {
      await records.retainLogout('renovacion-ficticia-1');
      await records.markWork(accountA, RetainedWork.some);
      store.failReads = true;
      await expectLater(records.read(), throwsStateError);
      await records.retainLogout('renovacion-ficticia-2');
      await records.markWork(
        accountB,
        RetainedWork.possible,
        keepStronger: true,
      );
      store.failReads = false;
      final snapshot = await records.read();
      expect(snapshot.logouts, hasLength(2));
      expect(snapshot.work, {
        SessionExitRecords.workEntry(accountA): RetainedWork.some,
        SessionExitRecords.workEntry(accountB): RetainedWork.possible,
      });
    },
  );

  test('una renovación retenida vence a los 30 días (ADR-004)', () async {
    await records.retainLogout('renovacion-ficticia-1');
    final logout = (await records.read()).logouts.single;
    now = now.add(
      SessionExitRecords.logoutRetention - const Duration(seconds: 1),
    );
    expect(records.hasExpired(logout), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(records.hasExpired(logout), isTrue);
  });

  test('una renovación sin instante legible no se da por vencida', () async {
    store.entries['logout_ficticia'] = jsonEncode({'v': 1, 'token': 'x'});
    final logout = (await records.read()).logouts.single;
    now = now.add(const Duration(days: 400));
    expect(records.hasExpired(logout), isFalse);
  });

  test(
    'las credenciales por retirar conservan la cuenta para reintentar',
    () async {
      await records.markCredentialRemoval(accountA);
      final removal = (await records.read()).removals.single;
      expect(removal.accountId, accountA);
      expect(removal.entry, SessionExitRecords.removalEntry(accountA));
      await records.forget(removal.entry);
      expect((await records.read()).removals, isEmpty);
    },
  );

  test('entradas ajenas o sin datos útiles se ignoran', () async {
    store.entries['otra_cosa'] = '{}';
    store.entries['logout_vacia'] = jsonEncode({'v': 1, 'token': ''});
    store.entries['creds_rara'] = '[]';
    final snapshot = await records.read();
    expect(snapshot.work, isEmpty);
    expect(snapshot.logouts, isEmpty);
    expect(snapshot.removals, isEmpty);
  });
}
