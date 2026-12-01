import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'session_exit_ports.dart';

/// Opciones del almacén seguro para lo que retiene el cierre de sesión.
///
/// Espacio de nombres propio: estas entradas nunca se mezclan con las claves
/// de las bases locales. `resetOnError: false`, como en ellas: ante un error
/// de descifrado se prefiere fallar a que el paquete borre su contenido.
const AndroidOptions sessionExitAndroidOptions = AndroidOptions(
  resetOnError: false,
  migrateWithBackup: true,
  storageNamespace: 'ovimobile_session_exit',
);

/// Entradas del cierre de sesión en el almacén seguro del sistema.
final class SecureSessionExitStore implements SessionExitStore {
  const SecureSessionExitStore([
    this._storage = const FlutterSecureStorage(
      aOptions: sessionExitAndroidOptions,
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<Map<String, String>> readAll() => _storage.readAll();

  @override
  Future<void> write(String entry, String value) =>
      _storage.write(key: entry, value: value);

  @override
  Future<void> delete(String entry) => _storage.delete(key: entry);
}
