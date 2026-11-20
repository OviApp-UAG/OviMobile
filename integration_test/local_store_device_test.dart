// Prueba en dispositivo (emulador o teléfono Android) con las
// implementaciones REALES: SQLCipher y el almacén seguro del sistema.
//
//   flutter test integration_test -d <dispositivo>
//
// Usa cuentas ficticias con un sufijo único y borra al terminar sus archivos
// y claves. No toca datos de otras cuentas.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show debugPrint;
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/device_storage.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

const ranch = 'rancho-ficticio-integracion';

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
  deviceId: 'dispositivo-ficticio-integracion',
  kind: 'WEIGHT_CREATE',
  authorizationRef: 'autorizacion-ficticia-integracion',
  payload: const {'peso_kg': 40.0, 'nota': 'dato ficticio de integración'},
);

void main() {
  late String operationId;
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final suffix = DateTime.now().microsecondsSinceEpoch;
  final accountA = 'cuenta-ficticia-integracion-a-$suffix';
  final accountB = 'cuenta-ficticia-integracion-b-$suffix';
  const secure = FlutterSecureStorage(aOptions: localKeyAndroidOptions);

  final opened = <LocalStore>[];
  final factory = deviceLocalStoreFactory();

  Future<LocalStore> open(String account) async {
    final store = await factory.open(account);
    store.bindAccess(
      (
        identity: (
          accountId: account,
          deviceId: 'dispositivo-ficticio-integracion',
        ),
        authorizationId: 'autorizacion-ficticia-integracion',
        permission: (
          ranchId: ranch,
          section: 'weights',
          capability: OfflineCapability.consult,
        ),
        generation: 1,
        lockGeneration: 1,
      ),
      () => true,
      (permission) =>
          permission.ranchId == ranch && permission.section == 'weights',
    );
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
    final prepared = await storeA.queue.prepare(operation());
    operationId = prepared.operationId;
    await storeA.queue.enqueue(prepared);
    await storeA.close();
    final reopenedA = await open(accountA);
    final readBack = await reopenedA.queue.find(ranch, operationId);
    expect(readBack, isNotNull);
    expect(readBack!.payload['nota'], 'dato ficticio de integración');
    expect(readBack.state, OperationState.onDevice);
    await reopenedA.close();

    // (2) El archivo en disco está cifrado.
    final bytes = File(pathA).readAsBytesSync();
    final header = ascii.decode(bytes.sublist(0, 15), allowInvalid: true);
    debugPrint('Primeros 16 bytes de A: ${bytes.sublist(0, 16)}');
    expect(header, isNot('SQLite format 3'));
    final text = latin1.decode(bytes);
    expect(text.contains('dato ficticio de integración'), isFalse);
    expect(text.contains(operationId), isFalse);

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
    debugPrint('Abrir A con clave incorrecta: ${failure.runtimeType}');
    expect(failure, isA<OpenFailed>());
    expect(File(pathA).existsSync(), isTrue);
    expect(File(pathA).readAsBytesSync(), bytes);

    // (3) La clave está en el almacén seguro y no en la base.
    final keyA = await secure.read(key: entryA);
    expect(keyA, isNotNull);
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
    final backA = await open(accountA);
    expect(await backA.queue.pendingCount(ranch), 1);
    await backA.close();
  });
}
