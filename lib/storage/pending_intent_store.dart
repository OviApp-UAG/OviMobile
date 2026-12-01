/// Intenciones de escritura en línea que aún no tienen resultado, por cuenta.
///
/// Por qué no viven en la base cifrada de la cuenta: esa base solo se abre
/// con una autorización offline vigente ligada a un rancho, y todas sus
/// tablas exigen `ranch_id` (cola de capturas offline de ADR-005). Una
/// escritura en línea a nivel de cuenta, como el alta del primer rancho, no
/// tiene rancho ni autorización offline: su intención se guarda aquí, en el
/// almacén seguro del sistema, sin abrir la base ni dar acceso a datos de
/// ningún rancho.
///
/// Solo se guarda lo necesario para repetir exactamente el mismo envío
/// (identificador y contenido). Nunca tokens ni contraseñas.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Almacén de intenciones pendientes: una entrada de texto por clave.
///
/// En el teléfono es el almacén seguro del sistema (Android Keystore), en un
/// espacio de nombres propio, separado del de las claves de las bases.
abstract interface class PendingIntentStore {
  /// Valor guardado en [entry], o `null` si no existe.
  Future<String?> read(String entry);

  Future<void> write(String entry, String value);

  /// Retira [entry]. Solo se llama cuando la intención ya tiene resultado.
  Future<void> delete(String entry);
}

/// Nombre de la entrada de la intención [kind] de [accountId].
///
/// El identificador de cuenta nunca aparece tal cual; se usa su SHA-256,
/// igual que en los nombres de las bases locales.
String pendingIntentEntry({required String kind, required String accountId}) {
  if (accountId.isEmpty) {
    throw ArgumentError.value(accountId, 'accountId', 'Vacío');
  }
  if (!_kind.hasMatch(kind)) {
    throw ArgumentError.value(kind, 'kind', 'Solo minúsculas y guion bajo');
  }
  final digest = sha256.convert(utf8.encode('ovimobile:$accountId'));
  return 'ovi_intent_${kind}_${digest.toString().substring(0, 40)}';
}

final RegExp _kind = RegExp(r'^[a-z][a-z_]{0,31}$');
