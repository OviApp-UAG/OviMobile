// Separación por cuenta y manejo de claves (A-22, RNF-02).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/migrations.dart';

import '../support/storage_fakes.dart';

const accountA = 'cuenta-ficticia-a';
const accountB = 'cuenta-ficticia-b';
const ranch = 'rancho-ficticio-1';

void main() {
  late FakePhone phone;

  setUp(() async => phone = await FakePhone.create());
  tearDown(() => phone.dispose());

  test('nombres de archivo y clave no exponen la cuenta', () {
    final a = AccountStorageNames.forAccount(accountA);
    final b = AccountStorageNames.forAccount(accountB);
    expect(a.fileName, isNot(contains(accountA)));
    expect(a.keyEntry, isNot(contains(accountA)));
    expect(a.fileName, isNot(b.fileName));
    expect(a.keyEntry, isNot(b.keyEntry));
    expect(AccountStorageNames.forAccount(accountA).fileName, a.fileName);
    expect(() => AccountStorageNames.forAccount(''), throwsArgumentError);
  });

  test(
    'A-22: A encola, cierra sesión, B no ve nada y A recupera sus pendientes',
    () async {
      final factory = phone.factory();

      final storeA = await factory.open(accountA);
      bindDraftAccess(storeA, ranch);
      final a1 = await enqueueTestOperation(storeA.queue, fakeOperation());
      final a2 = await enqueueTestOperation(storeA.queue, fakeOperation());
      await storeA.drafts.save(
        const Draft(
          draftId: 'borrador-a',
          ranchId: ranch,
          kind: 'BIRTH_CREATE',
          payload: {'nota': 'de A'},
        ),
      );
      await storeA.close();

      // B inicia sesión en el mismo teléfono, incluso en el mismo rancho.
      final storeB = await factory.open(accountB);
      bindDraftAccess(storeB, ranch);
      expect(await storeB.queue.pending(ranch), isEmpty);
      expect(await storeB.queue.pendingCountsByRanch(), isEmpty);
      expect(await storeB.queue.find(ranch, a1), isNull);
      expect(await storeB.drafts.list(ranch), isEmpty);
      final b1 = await enqueueTestOperation(storeB.queue, fakeOperation());
      await storeB.close();

      // Archivo y clave distintos.
      expect(phone.pathOf(accountA), isNot(phone.pathOf(accountB)));
      expect(File(phone.pathOf(accountA)).existsSync(), isTrue);
      expect(File(phone.pathOf(accountB)).existsSync(), isTrue);
      final keyA =
          phone.keys.entries[AccountStorageNames.forAccount(accountA).keyEntry];
      final keyB =
          phone.keys.entries[AccountStorageNames.forAccount(accountB).keyEntry];
      expect(keyA, isNotNull);
      expect(keyB, isNotNull);
      expect(keyA, isNot(keyB));
      expect(keyA, hasLength(64)); // 256 bits en hexadecimal

      // A vuelve: sus pendientes siguen intactos y no ve lo de B.
      final again = await factory.open(accountA);
      bindDraftAccess(again, ranch);
      addTearDown(again.close);
      expect((await again.queue.pending(ranch)).map((o) => o.operationId), [
        a1,
        a2,
      ]);
      expect(await again.queue.find(ranch, b1), isNull);
      expect((await again.drafts.find(ranch, 'borrador-a'))!.payload, {
        'nota': 'de A',
      });
    },
  );

  test(
    'dos aperturas simultáneas de una cuenta nueva usan una sola clave',
    () async {
      final factory = phone.factory();
      final stores = await Future.wait([
        factory.open(accountA),
        factory.open(accountA),
      ]);
      for (final store in stores) {
        await store.close();
      }
      final reopened = await factory.open(accountA);
      await reopened.close();
    },
  );

  test('la clave de una cuenta nunca se guarda en su base', () async {
    final store = await phone.factory().open(accountA);
    bindDraftAccess(store, ranch);
    await enqueueTestOperation(store.queue, fakeOperation());
    await store.close();
    final key =
        phone.keys.entries[AccountStorageNames.forAccount(accountA).keyEntry]!;

    final bytes = File(phone.pathOf(accountA)).readAsBytesSync();
    expect(String.fromCharCodes(bytes).contains(key), isFalse);
  });

  test('abrir el archivo de A con la clave de B se rechaza', () async {
    final factory = phone.factory();
    await (await factory.open(accountA)).close();
    await (await factory.open(accountB)).close();
    final keyB =
        phone.keys.entries[AccountStorageNames.forAccount(accountB).keyEntry]!;

    // Con la clave equivocada, el «cifrado» simulado lo impide.
    await expectLater(
      phone.opener.open(phone.pathOf(accountA), keyB),
      throwsA(isA<StateError>()),
    );
  });

  test('el archivo de A puesto en el lugar de B se rechaza por la cuenta '
      'registrada y no se modifica', () async {
    // Sin simular cifrado, para comprobar la segunda barrera: account_id.
    final plain = await FakePhone.create(checkKeys: false);
    addTearDown(plain.dispose);
    final factory = plain.factory();
    final storeA = await factory.open(accountA);
    bindDraftAccess(storeA, ranch);
    await enqueueTestOperation(storeA.queue, fakeOperation());
    await storeA.close();

    File(plain.pathOf(accountA)).copySync(plain.pathOf(accountB));
    final before = File(plain.pathOf(accountB)).readAsBytesSync();
    // B tiene su propia clave; el archivo, en cambio, es de A.
    plain.keys.entries[AccountStorageNames.forAccount(accountB).keyEntry] =
        'clave-ficticia-b';

    await expectLater(factory.open(accountB), throwsA(isA<AccountMismatch>()));
    expect(File(plain.pathOf(accountB)).readAsBytesSync(), before);
  });

  test(
    'un archivo existente sin clave no genera otra clave ni se toca',
    () async {
      final factory = phone.factory();
      final store = await factory.open(accountA);
      bindDraftAccess(store, ranch);
      await enqueueTestOperation(store.queue, fakeOperation());
      await store.close();
      final entry = AccountStorageNames.forAccount(accountA).keyEntry;
      final lostKey = phone.keys.entries.remove(entry);
      final before = File(phone.pathOf(accountA)).readAsBytesSync();

      await expectLater(factory.open(accountA), throwsA(isA<KeyUnavailable>()));
      expect(phone.keys.entries.containsKey(entry), isFalse);
      expect(File(phone.pathOf(accountA)).readAsBytesSync(), before);

      // Si la clave vuelve a estar disponible, todo sigue ahí.
      phone.keys.entries[entry] = lostKey!;
      final recovered = await factory.open(accountA);
      bindDraftAccess(recovered, ranch);
      addTearDown(recovered.close);
      expect(await recovered.queue.pendingCount(ranch), 1);
    },
  );

  test('si el almacén de claves falla, el fallo es tipado', () async {
    phone.keys.failReads = true;
    await expectLater(
      phone.factory().open(accountA),
      throwsA(isA<KeyUnavailable>()),
    );
    phone.keys
      ..failReads = false
      ..failWrites = true;
    await expectLater(
      phone.factory().open(accountA),
      throwsA(isA<KeyUnavailable>()),
    );
    // No se creó ningún archivo sin su clave.
    expect(File(phone.pathOf(accountA)).existsSync(), isFalse);
  });

  test('un archivo ajeno sin versión se rechaza sin modificarse', () async {
    final db = await phone.rawOpen(phone.pathOf(accountA));
    await db.execute('CREATE TABLE ajena (x TEXT)');
    await db.close();
    // Su clave «existe» para que la apertura llegue a leer el archivo.
    phone.keys.entries[AccountStorageNames.forAccount(accountA).keyEntry] =
        'clave-ficticia';

    await expectLater(
      phone.factory().open(accountA),
      throwsA(isA<AccountMismatch>()),
    );
    final check = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(check.close);
    expect(await readSchemaVersion(check), 0);
  });
}
