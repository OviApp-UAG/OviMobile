// Prueba en dispositivo (emulador o teléfono Android) con las
// implementaciones REALES: SQLCipher y el almacén seguro del sistema.
//
//   flutter test integration_test -d <dispositivo>
//
// Usa cuentas ficticias con un sufijo único y borra al terminar sus archivos
// y claves. No toca datos de otras cuentas.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/device_storage.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

const ranch = 'rancho-ficticio-integracion';
const draftId = 'borrador-ficticio-integracion';
const draftPayload = {'nota': 'borrador ficticio SQLCipher', 'peso_kg': 41};
const deviceId = 'dispositivo-ficticio-integracion';
const authorizationId = 'autorizacion-ficticia-integracion';

LocalStoreAccessContext testContext(String account, int generation) => (
  identity: (accountId: account, deviceId: deviceId),
  authorizationId: authorizationId,
  permission: (
    ranchId: ranch,
    section: 'weights',
    capability: OfflineCapability.consult,
  ),
  generation: generation,
  lockGeneration: generation,
);

bool testScope(OfflinePermission permission) =>
    permission.ranchId == ranch && permission.section == 'weights';

final class DeviceTestAccess extends ChangeNotifier
    implements LocalStoreAccessSource {
  LocalStoreAccessContext? _context;
  int _generation = 0;

  void authorize(String account) {
    _context = testContext(account, ++_generation);
    notifyListeners();
  }

  void lock() {
    _context = null;
    notifyListeners();
  }

  @override
  Listenable get localStoreAccessChanges => this;

  @override
  LocalStoreAccessDecision? get localStoreAccess => switch (_context) {
    final context? => (context: context, remaining: const Duration(minutes: 5)),
    null => null,
  };

  @override
  bool allowsStorage(
    LocalStoreAccessContext context,
    OfflinePermission permission,
  ) => _context == context && testScope(permission);
}

/// Almacén de claves que siempre entrega una clave equivocada.
final class WrongKeyStore implements LocalKeyStore {
  @override
  Future<String?> read(String entry) async => 'ab' * 32;

  @override
  Future<void> write(String entry, String value) async =>
      throw StateError('no debe escribir');
}

OperationCapture operation() => OperationCapture(
  ranchId: ranch,
  deviceId: deviceId,
  kind: 'WEIGHT_CREATE',
  authorizationRef: authorizationId,
  payload: const {'peso_kg': 40.0, 'nota': 'dato ficticio de integración'},
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final suffix = DateTime.now().microsecondsSinceEpoch;
  final accountA = 'cuenta-ficticia-integracion-a-$suffix';
  final accountB = 'cuenta-ficticia-integracion-b-$suffix';
  const secure = FlutterSecureStorage(aOptions: localKeyAndroidOptions);

  final opened = <LocalStore>[];
  final factory = deviceLocalStoreFactory();

  Future<LocalStore> open(String account) async {
    final store = await factory.open(account);
    store.bindAccess(testContext(account, 1), () => true, testScope);
    opened.add(store);
    return store;
  }

  tearDownAll(() async {
    for (final store in opened) {
      await store.close();
    }
    for (final account in [accountA, accountB]) {
      final path = await factory.pathFor(account);
      await cipher.deleteDatabase(path);
      await secure.delete(
        key: AccountStorageNames.forAccount(account).keyEntry,
      );
      expect(File(path).existsSync(), isFalse);
      expect(
        await secure.read(
          key: AccountStorageNames.forAccount(account).keyEntry,
        ),
        isNull,
      );
    }
  });

  testWidgets('almacenamiento cifrado por cuenta con implementaciones reales', (
    tester,
  ) async {
    final pathA = await factory.pathFor(accountA);
    final pathB = await factory.pathFor(accountB);
    final entryA = AccountStorageNames.forAccount(accountA).keyEntry;
    final entryB = AccountStorageNames.forAccount(accountB).keyEntry;
    expect(File(pathA).existsSync(), isFalse);

    // (1) Crear la base de A, encolar, cerrar y releer.
    final storeA = await open(accountA);
    await storeA.drafts.save(
      const Draft(
        draftId: draftId,
        ranchId: ranch,
        kind: 'WEIGHT_CREATE',
        payload: draftPayload,
      ),
    );
    final prepared = await storeA.queue.prepare(operation());
    final operationId = prepared.operationId;
    await storeA.queue.enqueue(prepared);
    final originalKey = await secure.read(key: entryA);
    expect(originalKey, isNotNull);
    await storeA.close();
    expect(File(pathA).existsSync(), isTrue);
    final reopenedA = await open(accountA);
    expect(
      (await reopenedA.drafts.find(ranch, draftId))?.payload,
      draftPayload,
    );
    final readBack = await reopenedA.queue.find(ranch, operationId);
    expect(readBack, isNotNull);
    expect(readBack!.payload['nota'], 'dato ficticio de integración');
    expect(readBack.state, OperationState.onDevice);
    expect((await reopenedA.queue.pending(ranch)).map((op) => op.operationId), [
      operationId,
    ]);
    await reopenedA.close();

    // (2) El archivo en disco está cifrado.
    final bytes = File(pathA).readAsBytesSync();
    final header = ascii.decode(bytes.sublist(0, 15), allowInvalid: true);
    expect(header, isNot('SQLite format 3'));
    final text = latin1.decode(bytes);
    expect(text.contains('dato ficticio de integración'), isFalse);
    expect(text.contains(operationId), isFalse);
    expect(text.contains(draftId), isFalse);
    expect(text.contains('borrador ficticio SQLCipher'), isFalse);

    // Con una clave incorrecta no se abre, y el archivo no se borra ni cambia.
    final wrongKey = LocalStoreFactory(
      opener: const SqlCipherDatabaseOpener(),
      keys: WrongKeyStore(),
    );
    Object? failure;
    try {
      opened.add(await wrongKey.open(accountA));
    } catch (error) {
      failure = error;
    }
    expect(failure, isA<OpenFailed>());
    expect(File(pathA).existsSync(), isTrue);
    expect(File(pathA).readAsBytesSync(), bytes);

    // (3) La clave está en el almacén seguro y no en la base.
    final keyA = await secure.read(key: entryA);
    expect(keyA, isNotNull);
    expect(keyA == originalKey, isTrue);
    expect(keyA, hasLength(64));
    expect(text.contains(keyA!), isFalse);
    final rawA = await cipher.openDatabase(
      pathA,
      password: keyA,
      singleInstance: false,
    );
    final meta = await rawA.query('meta');
    await rawA.close();
    expect(
      meta.map((r) => r['key']),
      unorderedEquals(['account_id', 'created_at']),
    );
    expect(meta.any((r) => r['value'] == keyA), isFalse);

    // (4) B obtiene archivo y clave distintos y no ve lo de A.
    final storeB = await open(accountB);
    expect(await storeB.drafts.find(ranch, draftId), isNull);
    expect(await storeB.queue.pending(ranch), isEmpty);
    expect(await storeB.queue.find(ranch, operationId), isNull);
    expect(await storeB.queue.pendingCountsByRanch(), isEmpty);
    await storeB.close();
    expect(pathB, isNot(pathA));
    expect(File(pathB).existsSync(), isTrue);
    final keyB = await secure.read(key: entryB);
    expect(keyB, isNotNull);
    expect(keyB, isNot(keyA));

    // El archivo de A con la clave de B tampoco se abre.
    Object? crossFailure;
    try {
      final db = await cipher.openDatabase(
        pathA,
        password: keyB,
        singleInstance: false,
      );
      try {
        await db.rawQuery('SELECT COUNT(*) FROM sqlite_master');
      } finally {
        await db.close();
      }
    } catch (error) {
      crossFailure = error;
    }
    expect(crossFailure, isNotNull);
    expect(File(pathA).readAsBytesSync(), bytes);

    // A vuelve y sus pendientes siguen intactos.
    final access = DeviceTestAccess();
    final controller = LocalStoreController(
      access: access,
      openStore: factory.open,
    );
    final release = Completer<void>();
    try {
      access.authorize(accountA);
      await controller.idle;
      final backA = controller.requireStore();
      expect((await backA.drafts.find(ranch, draftId))?.payload, draftPayload);
      expect((await backA.queue.pending(ranch)).map((op) => op.operationId), [
        operationId,
      ]);

      // Read through SQLCipher, then hold the admitted work before delivery.
      final read = Completer<void>();
      final result = backA.runWithAccess(() async {
        try {
          final draft = await backA.drafts.find(ranch, draftId);
          expect(draft?.payload, draftPayload);
          read.complete();
          await release.future;
          return draft;
        } catch (error, stack) {
          if (!read.isCompleted) read.completeError(error, stack);
          rethrow;
        }
      });
      final denied = throwsA(isA<LocalAccessDenied>());
      final withheld = expectLater(result, denied);
      await read.future;
      access.lock();
      expect(controller.store, isNull);
      await expectLater(backA.queue.find(ranch, operationId), denied);
      var drained = false;
      final closing = controller.idle.then((_) => drained = true);
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      expect(backA.isClosed, isFalse);
      release.complete();
      await withheld;
      await closing;
      expect(backA.isClosed, isTrue);
      expect(File(pathA).existsSync(), isTrue);
      expect(await secure.read(key: entryA) == originalKey, isTrue);

      access.authorize(accountA);
      await controller.idle;
      final afterUnlock = controller.requireStore();
      expect(identical(afterUnlock, backA), isFalse);
      expect(
        (await afterUnlock.drafts.find(ranch, draftId))?.payload,
        draftPayload,
      );
      expect(
        (await afterUnlock.queue.pending(ranch)).map((op) => op.operationId),
        [operationId],
      );
      await expectLater(backA.drafts.find(ranch, draftId), denied);
      await expectLater(storeA.queue.find(ranch, operationId), denied);
      expect(await secure.read(key: entryA) == originalKey, isTrue);
    } finally {
      if (!release.isCompleted) release.complete();
      controller.dispose();
      await controller.idle;
      access.dispose();
    }
  });
}
