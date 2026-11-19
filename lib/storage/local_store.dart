import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'download_repository.dart';
import 'draft_repository.dart';
import 'local_store_failure.dart';
import 'migrations.dart';
import 'operation_queue.dart';
import 'schema.dart';
import 'storage_clock.dart';

/// Almacén de claves de las bases locales.
///
/// En el teléfono es el almacén seguro del sistema (Android Keystore). No
/// expone borrado: la aplicación nunca descarta una clave por su cuenta.
abstract interface class LocalKeyStore {
  /// Valor guardado en [entry], o `null` si no existe.
  Future<String?> read(String entry);

  Future<void> write(String entry, String value);
}

/// Abre el archivo SQLite de una cuenta.
///
/// En el teléfono usa SQLCipher con la clave recibida; en pruebas del equipo,
/// SQLite sin cifrado.
abstract interface class LocalDatabaseOpener {
  /// Carpeta privada donde viven las bases de la aplicación.
  Future<String> databaseDirectory();

  Future<bool> exists(String path);

  /// Abre (o crea) la base en [path] con [key]. No crea tablas.
  Future<Database> open(String path, String key);
}

/// Nombres derivados de la cuenta: archivo y entrada de la clave.
///
/// El identificador de cuenta nunca aparece tal cual; se usa su SHA-256.
final class AccountStorageNames {
  factory AccountStorageNames.forAccount(String accountId) {
    if (accountId.isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'Vacío');
    }
    final digest = sha256.convert(utf8.encode('ovimobile:$accountId'));
    final hex = digest.toString().substring(0, 40);
    return AccountStorageNames._('ovi_$hex.db', 'ovi_db_key_$hex');
  }

  const AccountStorageNames._(this.fileName, this.keyEntry);

  final String fileName;
  final String keyEntry;
}

/// Almacenamiento local abierto de **una** cuenta.
final class LocalStore {
  LocalStore._(this.accountId, this._db, StorageClock clock)
    : queue = OperationQueue(_db, clock: clock),
      drafts = DraftRepository(_db, clock: clock),
      downloads = DownloadRepository(_db, clock: clock);

  /// Cuenta dueña de este almacenamiento.
  final String accountId;
  final Database _db;

  final OperationQueue queue;
  final DraftRepository drafts;
  final DownloadRepository downloads;

  bool _closed = false;

  bool get isClosed => _closed;

  /// Cierra la base. Los datos permanecen cifrados en el archivo.
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _db.close();
  }
}

/// Firma de la función que abre el almacenamiento de una cuenta.
typedef LocalStoreOpenFn = Future<LocalStore> Function(String accountId);

/// Abre el almacenamiento de cada cuenta: deriva archivo y clave, verifica
/// que el archivo sea de esa cuenta y aplica las migraciones.
final class LocalStoreFactory {
  LocalStoreFactory({
    required this._opener,
    required this._keys,
    List<Migration> migrations = schemaMigrations,
    this._clock = utcNow,
    Random? random,
  }) : _migrations = migrations,
       _random = random ?? Random.secure() {
    validateMigrations(migrations);
  }

  final LocalDatabaseOpener _opener;
  final LocalKeyStore _keys;
  final List<Migration> _migrations;
  final StorageClock _clock;
  final Random _random;

  static const String _accountKey = 'account_id';
  static const String _createdKey = 'created_at';

  /// Ruta del archivo de [accountId] en este dispositivo.
  Future<String> pathFor(String accountId) async => p.join(
    await _opener.databaseDirectory(),
    AccountStorageNames.forAccount(accountId).fileName,
  );

  /// Aperturas en orden: dos aperturas simultáneas de una cuenta nueva nunca
  /// generan dos claves distintas.
  Future<void> _serial = Future<void>.value();

  /// Abre el almacenamiento de [accountId].
  ///
  /// Lanza un [LocalStoreFailure]. En ningún caso borra ni recrea el archivo
  /// ni reemplaza una clave existente.
  Future<LocalStore> open(String accountId) {
    final result = _serial.then((_) => _open(accountId));
    _serial = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<LocalStore> _open(String accountId) async {
    final names = AccountStorageNames.forAccount(accountId);
    final path = await pathFor(accountId);
    final exists = await _opener.exists(path);
    final key = await _obtainKey(names.keyEntry, fileExists: exists);

    final Database db;
    try {
      db = await _opener.open(path, key);
    } catch (error) {
      throw OpenFailed(cause: error);
    }

    try {
      await _prepare(db, accountId);
    } catch (_) {
      await _closeQuietly(db);
      rethrow;
    }
    return LocalStore._(accountId, db, _clock);
  }

  Future<String> _obtainKey(String entry, {required bool fileExists}) async {
    String? key;
    try {
      key = await _keys.read(entry);
    } catch (error) {
      throw KeyUnavailable(cause: error);
    }
    if (key != null && key.isNotEmpty) {
      return key;
    }
    if (fileExists) {
      // Hay datos, pero su clave no aparece: nunca se genera otra clave
      // (dejaría los datos ilegibles) ni se recrea el archivo.
      throw const KeyUnavailable();
    }
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final generated = bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    try {
      await _keys.write(entry, generated);
      final stored = await _keys.read(entry);
      if (stored != generated) {
        throw const KeyUnavailable();
      }
    } on KeyUnavailable {
      rethrow;
    } catch (error) {
      throw KeyUnavailable(cause: error);
    }
    return generated;
  }

  Future<void> _prepare(Database db, String accountId) async {
    final int version;
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      // Primera lectura real: con una clave incorrecta, SQLCipher falla aquí.
      version = await readSchemaVersion(db);
      if (version == 0) {
        final tables = await db.rawQuery(
          "SELECT COUNT(*) AS n FROM sqlite_master WHERE type = 'table'",
        );
        if ((tables.single['n']! as int) > 0) {
          // Archivo con contenido pero sin versión: no es nuestro.
          throw const AccountMismatch();
        }
      } else {
        final rows = await db.query(
          'meta',
          columns: ['value'],
          where: 'key = ?',
          whereArgs: [_accountKey],
        );
        if (rows.isEmpty || rows.single['value'] != accountId) {
          throw const AccountMismatch();
        }
      }
    } on LocalStoreFailure {
      rethrow;
    } catch (error) {
      throw OpenFailed(cause: error);
    }

    await runMigrations(
      db,
      _migrations,
      onCreate: (txn) async {
        await txn.insert('meta', {'key': _accountKey, 'value': accountId});
        await txn.insert('meta', {
          'key': _createdKey,
          'value': formatInstant(_clock()),
        });
      },
    );
  }

  static Future<void> _closeQuietly(Database db) async {
    try {
      await db.close();
    } catch (_) {
      // El fallo original es el que importa.
    }
  }
}
