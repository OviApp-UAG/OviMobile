// ignore: use_string_in_part_of_directives
part of ovimobile_storage;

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
  LocalStore._(
    this.accountId,
    this._db,
    StorageClock clock,
    this._onCloseFailure,
    this._downloadVerifier, {
    bool supportsDelivery = true,
  }) {
    downloads = DownloadRepository._(
      _db,
      admit: _admit,
      context: () => _accessContext,
      verifier: () => _downloadVerifier,
      clock: clock,
      supportsDelivery: supportsDelivery,
    );
    queue = OperationQueue(
      _db,
      admit: _admit,
      context: () => _accessContext,
      clock: clock,
      supportsDelivery: supportsDelivery,
    );
    drafts = DraftRepository(
      _db,
      admit: _admit,
      clock: clock,
      context: () => _accessContext,
      supportsDelivery: supportsDelivery,
    );
  }

  /// Cuenta dueña de este almacenamiento.
  final String accountId;
  final Database _db;
  final void Function(CloseUncertain) _onCloseFailure;

  late final OperationQueue queue;
  late final DraftRepository drafts;
  late final DownloadRepository downloads;

  bool _closed = false;
  LocalStoreAccessContext? _accessContext;
  bool Function()? _isCurrent;
  bool Function(OfflinePermission)? _allows;
  QueueMaintenanceAuthorizer? _queueMaintenance;
  final _DownloadCoverageVerifier? _downloadVerifier;
  var _admitted = 0;
  Completer<void>? _drained;
  Future<void>? _closing;

  bool get isClosed => _closed;
  LocalStoreAccessContext? get accessContext => _accessContext;

  Future<Map<String, Object?>?> readAnimalConsultation(
    String ranchId,
    String key,
  ) => _admit(ranchId, OfflineCapability.consult, (allows) async {
    if (!allows('inventory')) throw const LocalAccessDenied();
    final access = _accessContext!;
    final rows = await _db.query(
      'animal_consultations',
      columns: ['payload'],
      where:
          'ranch_id = ? AND device_id = ? AND grant_id = ? AND cache_key = ?',
      whereArgs: [
        ranchId,
        access.identity.deviceId,
        access.authorizationId,
        key,
      ],
    );
    return rows.isEmpty
        ? null
        : decodeJsonObject(rows.single['payload']! as String);
  });

  Future<void> saveAnimalConsultation(
    String ranchId,
    Map<String, Map<String, Object?>> entries,
  ) => _admit(ranchId, OfflineCapability.consult, (allows) async {
    if (!allows('inventory')) throw const LocalAccessDenied();
    final access = _accessContext!;
    await _db.transaction((txn) async {
      final deviceId = access.identity.deviceId;
      final grantId = access.authorizationId;
      await txn.delete(
        'animal_consultations',
        where: 'ranch_id = ? AND device_id = ? AND grant_id <> ?',
        whereArgs: [ranchId, deviceId, grantId],
      );
      for (final entry in entries.entries) {
        await txn.insert('animal_consultations', {
          'ranch_id': ranchId,
          'device_id': deviceId,
          'grant_id': grantId,
          'cache_key': entry.key,
          'payload': jsonEncode(entry.value),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      if (!allows('inventory')) throw const LocalAccessDenied();
    });
  });

  Future<void> clearAnimalConsultations(String ranchId) =>
      _admit(ranchId, OfflineCapability.consult, (allows) async {
        if (!allows('inventory')) throw const LocalAccessDenied();
        await _db.delete(
          'animal_consultations',
          where: 'ranch_id = ?',
          whereArgs: [ranchId],
        );
      });

  /// The delivery opening has no UI or business-read permissions.
  Future<void> deliver(
    ApiClient api,
    OfflineIdentity identity,
    bool Function() current,
    void Function(String, String) onWithdrawn,
  ) async {
    if (identity.accountId != accountId ||
        _accessContext != null ||
        _closed ||
        _closing != null) {
      throw const LocalAccessDenied();
    }
    await deliverQueue(_db, api, identity, current, onWithdrawn);
  }

  Future<Set<String>> withdrawnRanches(
    OfflineIdentity identity,
    String grantId,
  ) async {
    if (identity.accountId != accountId || _closed || _closing != null) {
      throw const LocalAccessDenied();
    }
    final rows = await _db.query(
      'withdrawn_grants',
      columns: ['ranch_id'],
      where: 'device_id = ? AND authorization_ref = ?',
      whereArgs: [identity.deviceId, grantId],
    );
    return {for (final row in rows) row['ranch_id']! as String};
  }

  void _requireMetadataOpening(OfflineIdentity identity) {
    if (identity.accountId != accountId ||
        _accessContext != null ||
        _closed ||
        _closing != null) {
      throw const LocalAccessDenied();
    }
  }

  Future<OfflineAuthorizationMetadata?> loadGrant(
    OfflineIdentity identity,
  ) async {
    _requireMetadataOpening(identity);
    final rows = await _db.rawQuery(
      'SELECT g.* FROM offline_grants g WHERE device_id = ? '
      'AND NOT EXISTS (SELECT 1 FROM withdrawn_grants w WHERE w.device_id = g.device_id '
      "AND w.authorization_ref = g.grant_id AND w.ranch_id = '')",
      [identity.deviceId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final permissions = jsonDecode(row['permissions']! as String) as List;
    return OfflineAuthorizationMetadata(
      authorization: OfflineAuthorization(
        id: row['grant_id']! as String,
        identity: identity,
        serverReferenceAt: parseInstant(row['server_reference_at']! as String),
        expiresAt: parseInstant(row['expires_at']! as String),
        permissions: {
          for (final p in permissions)
            (
              ranchId: p[0] as String,
              section: p[1] as String,
              capability: OfflineCapability.values.byName(p[2] as String),
            ),
        },
      ),
      referenceReading: MonotonicReading(
        Duration(microseconds: row['elapsed_us']! as int),
        row['boot_id']! as String,
      ),
    );
  }

  Future<void> saveGrant(
    OfflineAuthorizationMetadata metadata,
    bool Function() current,
  ) async {
    final grant = metadata.authorization;
    _requireMetadataOpening(grant.identity);
    await _db.transaction((txn) async {
      final revoked = await txn.query(
        'withdrawn_grants',
        columns: ['authorization_ref'],
        where: "authorization_ref = ? AND device_id = ? AND ranch_id = ''",
        whereArgs: [grant.id, grant.identity.deviceId],
      );
      final saved = await txn.query(
        'offline_grants',
        columns: ['server_reference_at'],
        where: 'device_id = ?',
        whereArgs: [grant.identity.deviceId],
      );
      if (!current() ||
          revoked.isNotEmpty ||
          saved.isNotEmpty &&
              parseInstant(saved.single['server_reference_at']! as String)
                  .isAfter(grant.serverReferenceAt)) {
        throw const LocalAccessDenied();
      }
      await txn.insert('offline_grants', {
        'device_id': grant.identity.deviceId,
        'grant_id': grant.id,
        'server_reference_at': formatInstant(grant.serverReferenceAt),
        'expires_at': formatInstant(grant.expiresAt),
        'boot_id': metadata.referenceReading.continuityId,
        'elapsed_us': metadata.referenceReading.elapsed.inMicroseconds,
        'permissions': jsonEncode([
          for (final p in grant.permissions)
            [p.ranchId, p.section, p.capability.name],
        ]),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (!current()) throw const LocalAccessDenied();
    });
  }

  Future<void> withdrawGrant(
    OfflineIdentity identity,
    String grantId,
    Set<String> ranches,
  ) async {
    _requireMetadataOpening(identity);
    await _db.transaction((txn) async {
      for (final ranch in ranches) {
        await txn.insert('withdrawn_grants', {
          'device_id': identity.deviceId,
          'authorization_ref': grantId,
          'ranch_id': ranch,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
  }

  /// An opening can only be bound once, even if the same account returns.
  void bindAccess(
    LocalStoreAccessContext context,
    bool Function() isCurrent,
    bool Function(OfflinePermission) allows, {
    QueueMaintenanceAuthorizer? queueMaintenance,
  }) {
    if (context.identity.accountId != accountId) throw const AccountMismatch();
    if (_accessContext != null || _closing != null || _closed) {
      throw const LocalAccessDenied();
    }
    _accessContext = context;
    _isCurrent = isCurrent;
    _allows = allows;
    _queueMaintenance = queueMaintenance;
  }

  Future<T> _admit<T>(
    String ranchId,
    OfflineCapability? capability,
    Future<T> Function(bool Function(String section) allows) work, {
    StorageWrite? write,
    QueueMaintenanceAction? maintenance,
  }) {
    final used = <String>{};
    bool permits(String section) {
      _requireCurrentAccess();
      if (maintenance != null) {
        return _queueMaintenance?.call(maintenance, _accessContext!, section) ==
            true;
      }
      if (capability == null) return false;
      return _allows?.call((
            ranchId: ranchId,
            section: section,
            capability: capability,
          )) ==
          true;
    }

    return _runWithAccess(
      () {
        if (ranchId != _accessContext?.permission.ranchId) {
          throw const LocalAccessDenied();
        }
        return work((section) {
          if (!permits(section)) return false;
          used.add(section);
          return true;
        });
      },
      revalidate: () {
        if (!used.every(permits)) throw const LocalAccessDenied();
      },
      write: write,
    );
  }

  void _requireCurrentAccess() {
    if (_closing != null || _closed || _isCurrent?.call() != true) {
      throw const LocalAccessDenied();
    }
  }

  /// Keeps the connection open for the returned future and withholds results
  /// after invalidation. Draft and queue methods record their own admission.
  ///
  /// Await all asynchronous work started by the callback. Do not await close()
  /// or the controller's idle future from inside it: both can wait for this
  /// callback to finish. Invalidation does not undo a committed transaction.
  Future<T> runWithAccess<T>(Future<T> Function() work) => _runWithAccess(work);

  Future<T> _runWithAccess<T>(
    Future<T> Function() work, {
    void Function()? revalidate,
    StorageWrite? write,
  }) async {
    _requireCurrentAccess();
    _admitted++;
    void verifyDelivery() {
      try {
        _requireCurrentAccess();
        revalidate?.call();
      } on LocalAccessDenied {
        if (write?.committed == true) {
          throw const LocalWriteCommittedButAccessRevoked();
        }
        rethrow;
      }
    }

    try {
      final T result;
      try {
        result = await work();
      } on LocalWriteDeliveryFailure {
        rethrow;
      } catch (_) {
        verifyDelivery();
        rethrow;
      }
      verifyDelivery();
      return result;
    } finally {
      if (--_admitted == 0) _drained?.complete();
    }
  }

  /// Cierra la base. Los datos permanecen cifrados en el archivo.
  Future<void> close() => _closing ??= _drainAndClose();

  Future<void> _drainAndClose() async {
    if (_admitted != 0) {
      _drained = Completer<void>();
      await _drained!.future;
    }
    try {
      await _db.close();
    } catch (error) {
      // A driver exception does not establish whether the handle is closed.
      final failure = CloseUncertain(error);
      _onCloseFailure(failure);
      throw failure;
    }
    _closed = true;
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
  CloseUncertain? _closeFailure;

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
    if (_closeFailure case final failure?) throw failure;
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
      try {
        await db.close();
      } catch (error) {
        final failure = CloseUncertain(error);
        _recordCloseFailure(failure);
        throw failure;
      }
      rethrow;
    }
    return LocalStore._(
      accountId,
      db,
      _clock,
      _recordCloseFailure,
      null,
      supportsDelivery: _migrations.length >= 3,
    );
  }

  void _recordCloseFailure(CloseUncertain failure) => _closeFailure ??= failure;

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
}
