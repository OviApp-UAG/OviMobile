import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

import 'local_store.dart';
import 'pending_intent_store.dart';

/// Opciones del almacén seguro en Android.
///
/// - `resetOnError: false`: ante un error de descifrado el paquete, por
///   omisión, **borra todo** su contenido; aquí se prefiere fallar y avisar,
///   porque perder la clave deja ilegibles los pendientes.
/// - `storageNamespace`: aísla estas entradas (y sus alias en el Keystore)
///   de cualquier otro uso futuro del almacén seguro, como los tokens.
const AndroidOptions localKeyAndroidOptions = AndroidOptions(
  resetOnError: false,
  migrateWithBackup: true,
  storageNamespace: 'ovimobile_local_db_keys',
);

/// Claves en el almacén seguro del sistema (Android Keystore).
final class SecureLocalKeyStore implements LocalKeyStore {
  const SecureLocalKeyStore([
    this._storage = const FlutterSecureStorage(
      aOptions: localKeyAndroidOptions,
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String entry) => _storage.read(key: entry);

  @override
  Future<void> write(String entry, String value) =>
      _storage.write(key: entry, value: value);
}

/// Opciones del almacén seguro para las intenciones de escritura en línea
/// sin resultado (por ejemplo, el alta de un rancho en duda).
///
/// Espacio de nombres propio: estas entradas nunca se mezclan con las claves
/// de las bases locales ni comparten su ciclo de vida. `resetOnError: false`
/// por la misma razón que arriba: ante un error se prefiere fallar y avisar
/// antes que borrar un pendiente.
const AndroidOptions pendingIntentAndroidOptions = AndroidOptions(
  resetOnError: false,
  migrateWithBackup: true,
  storageNamespace: 'ovimobile_pending_intents',
);

/// Intenciones pendientes en el almacén seguro del sistema.
final class SecurePendingIntentStore implements PendingIntentStore {
  const SecurePendingIntentStore([
    this._storage = const FlutterSecureStorage(
      aOptions: pendingIntentAndroidOptions,
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String entry) => _storage.read(key: entry);

  @override
  Future<void> write(String entry, String value) =>
      _storage.write(key: entry, value: value);

  @override
  Future<void> delete(String entry) => _storage.delete(key: entry);
}

/// Bases cifradas con SQLCipher en la carpeta privada de la aplicación.
final class SqlCipherDatabaseOpener implements LocalDatabaseOpener {
  const SqlCipherDatabaseOpener();

  @override
  Future<String> databaseDirectory() => cipher.getDatabasesPath();

  @override
  Future<bool> exists(String path) => File(path).exists();

  @override
  Future<cipher.Database> open(String path, String key) => cipher.openDatabase(
    path,
    password: key,
    // Una instancia por apertura: cerrar la de una cuenta nunca afecta a otra
    // ni reutiliza una conexión abierta con otra clave.
    singleInstance: false,
  );
}

/// Fábrica con las implementaciones reales del teléfono.
LocalStoreFactory deviceLocalStoreFactory() => _deviceFactory;

// A rebuilt widget tree must not bypass an uncertain native close.
final _deviceFactory = LocalStoreFactory(
  opener: const SqlCipherDatabaseOpener(),
  keys: const SecureLocalKeyStore(),
);
