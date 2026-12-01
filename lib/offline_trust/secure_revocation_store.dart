import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'revocation_records.dart';

/// Opciones del almacén seguro para el registro de retiros.
///
/// Igual que las claves de las bases locales: ante un error de descifrado se
/// prefiere fallar (y negar el acceso) a que el paquete borre su contenido,
/// porque perder el registro volvería a mostrar datos retirados.
const AndroidOptions revocationAndroidOptions = AndroidOptions(
  resetOnError: false,
  migrateWithBackup: true,
  storageNamespace: 'ovimobile_revocations',
);

/// Registro de retiros en el almacén seguro del sistema (Android Keystore).
///
/// Una entrada por cuenta. El identificador de cuenta no aparece tal cual:
/// se usa su SHA-256, como en los nombres de las bases locales.
final class SecureRevocationRecordStore implements RevocationRecordStore {
  const SecureRevocationRecordStore([
    this._storage = const FlutterSecureStorage(
      aOptions: revocationAndroidOptions,
    ),
  ]);

  final FlutterSecureStorage _storage;

  static String entryFor(String accountId) {
    if (accountId.isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'Vacío');
    }
    final digest = sha256.convert(utf8.encode('ovimobile:$accountId'));
    return 'ovi_revocations_${digest.toString().substring(0, 40)}';
  }

  @override
  Future<String?> read(String accountId) =>
      _storage.read(key: entryFor(accountId));

  @override
  Future<void> write(String accountId, String value) =>
      _storage.write(key: entryFor(accountId), value: value);
}
