// Dobles del almacenamiento local, exclusivos de las pruebas del equipo.
//
// Usan SQLite sin cifrado (sqflite_common_ffi). El cifrado real solo se
// comprueba en el emulador (integration_test/).

import 'dart:io';

import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/migrations.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/schema.dart';
import 'package:ovimobile/storage/storage_admission.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void bindDraftAccess(
  LocalStore store,
  String ranchId, {
  bool Function()? current,
  bool Function(OfflinePermission)? allows,
  QueueMaintenanceAuthorizer? queueMaintenance,
}) {
  store.bindAccess(
    (
      identity: (
        accountId: store.accountId,
        deviceId: 'dispositivo-ficticio-1',
      ),
      authorizationId: 'autorizacion-ficticia-1',
      permission: (
        ranchId: ranchId,
        section: 'reproduction',
        capability: OfflineCapability.consult,
      ),
      generation: 1,
      lockGeneration: 1,
    ),
    current ?? () => true,
    allows ?? (_) => true,
    queueMaintenance: queueMaintenance,
  );
}

/// Almacén de claves en memoria. Puede simular fallos del sistema.
final class InMemoryKeyStore implements LocalKeyStore {
  final Map<String, String> entries = {};
  bool failReads = false;
  bool failWrites = false;

  @override
  Future<String?> read(String entry) async {
    if (failReads) {
      throw StateError('almacén de claves de prueba no disponible');
    }
    return entries[entry];
  }

  @override
  Future<void> write(String entry, String value) async {
    if (failWrites) {
      throw StateError('almacén de claves de prueba no disponible');
    }
    entries[entry] = value;
  }
}

/// Abre archivos SQLite en una carpeta temporal que hace las veces de la
/// carpeta privada del teléfono.
///
/// Con [checkKeys] imita a SQLCipher: recuerda con qué clave se creó cada
/// archivo y rechaza abrirlo con otra.
final class FfiDatabaseOpener implements LocalDatabaseOpener {
  FfiDatabaseOpener(this.directory, {this.checkKeys = true});

  final String directory;
  final bool checkKeys;
  final Map<String, String> _keyByPath = {};
  final List<String> openedPaths = [];

  @override
  Future<String> databaseDirectory() async => directory;

  @override
  Future<bool> exists(String path) => File(path).exists();

  @override
  Future<Database> open(String path, String key) async {
    if (checkKeys) {
      final known = _keyByPath[path];
      if (known != null && known != key) {
        throw StateError('clave incorrecta (simulada)');
      }
      _keyByPath[path] = key;
    }
    openedPaths.add(path);
    return databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
  }
}

/// «Teléfono» de prueba: carpeta temporal, almacén de claves y fábrica.
final class FakePhone {
  FakePhone._(this.directory, this.keys, this.opener);

  static Future<FakePhone> create({bool checkKeys = true}) async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('ovimobile_prueba_');
    return FakePhone._(
      dir.path,
      InMemoryKeyStore(),
      FfiDatabaseOpener(dir.path, checkKeys: checkKeys),
    );
  }

  final String directory;
  final InMemoryKeyStore keys;
  final FfiDatabaseOpener opener;

  LocalStoreFactory factory({
    List<Migration> migrations = schemaMigrations,
    DateTime Function()? clock,
  }) => LocalStoreFactory(
    opener: opener,
    keys: keys,
    migrations: migrations,
    clock: clock ?? fixedClock(),
  );

  /// Abre la base de [path] directamente, sin pasar por la fábrica.
  Future<Database> rawOpen(String path) => databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(singleInstance: false),
  );

  String pathOf(String accountId) =>
      p.join(directory, AccountStorageNames.forAccount(accountId).fileName);

  Future<void> dispose() async {
    try {
      await Directory(directory).delete(recursive: true);
    } on FileSystemException {
      // En Windows un archivo puede seguir bloqueado un instante.
    }
  }
}

/// Reloj que avanza un segundo en cada lectura, desde una fecha ficticia.
DateTime Function() fixedClock() {
  var tick = 0;
  return () => DateTime.utc(2026, 11, 19, 12).add(Duration(seconds: tick++));
}

/// Operación de prueba con datos claramente ficticios.
OperationCapture fakeOperation({
  String ranchId = 'rancho-ficticio-1',
  String kind = 'WEIGHT_CREATE',
  String deviceId = 'dispositivo-ficticio-1',
  String? authorizationRef = 'autorizacion-ficticia-1',
  Map<String, Object?>? payload,
}) => OperationCapture(
  ranchId: ranchId,
  deviceId: deviceId,
  kind: kind,
  resourceId: 'animal-ficticio-1',
  baseVersion: 3,
  effectiveDate: '2026-11-18',
  authorizationRef: authorizationRef,
  captureContext: const {'declared_at': '2026-11-18T15:00:00Z'},
  payload: payload ?? const {'peso_kg': 41.5, 'nota': 'dato ficticio'},
);

Future<String> enqueueTestOperation(
  OperationQueue queue,
  OperationCapture capture,
) async {
  final prepared = await queue.prepare(capture);
  await queue.enqueue(prepared);
  return prepared.operationId;
}
