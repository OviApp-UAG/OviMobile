/// Identidad de operación para escrituras (ADR-005 y ADR-008).
library;

import 'dart:math';

final Random _secureRandom = Random.secure();

/// Genera un `operation_id` nuevo: UUID versión 4 (RFC 9562) en minúsculas,
/// con 122 bits aleatorios de [Random.secure].
///
/// Se genera una sola vez por intención; un reintento de la misma intención
/// reutiliza el identificador ya generado.
String newOperationId() {
  final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
  // Versión 4: los cuatro bits altos del byte 6 valen 0100.
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  // Variante RFC 9562: los dos bits altos del byte 8 valen 10.
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
  return '${hex.sublist(0, 4).join()}-'
      '${hex.sublist(4, 6).join()}-'
      '${hex.sublist(6, 8).join()}-'
      '${hex.sublist(8, 10).join()}-'
      '${hex.sublist(10, 16).join()}';
}
