/// Identidad del contexto de arranque (`boot_context_id` de DOC-002 §1.6.13).
///
/// Reglas 4.3: la referencia del servidor se relaciona con un contador
/// monotónico **y** con el arranque en que se leyó. Dos lecturas del contador
/// solo son comparables si pertenecen al mismo arranque.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

final _canonicalUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// Indica si [value] es un UUID en su forma canónica en minúsculas.
///
/// El contrato declara `boot_context_id` como UUID: una continuidad que no
/// lo sea no se puede informar al servidor y la captura queda sin contexto
/// de arranque comprobable.
bool isCanonicalUuid(String value) => _canonicalUuid.hasMatch(value);

/// Espacio de nombres propio de OviMobile para los UUID v5 de arranque.
/// Es un valor fijo y público; no es un secreto.
const String bootContextNamespace = '6f1d1c0a-7a55-4c3e-9b1f-3d2c5a8e4b17';

/// UUID v5 (RFC 9562 §5.5) que identifica un arranque de este dispositivo.
///
/// Se deriva de la identidad de instalación y del contador de arranques del
/// sistema: es el mismo en todas las lecturas de un arranque y cambia al
/// reiniciar. No se guarda ni necesita almacenamiento propio.
String bootContextId({required String deviceId, required int bootCount}) {
  if (deviceId.isEmpty) {
    throw ArgumentError.value(deviceId, 'deviceId', 'Vacío');
  }
  if (bootCount < 0) {
    throw ArgumentError.value(bootCount, 'bootCount', 'Negativo');
  }
  final namespace = [
    for (var i = 0; i < 32; i += 2)
      int.parse(
        bootContextNamespace.replaceAll('-', '').substring(i, i + 2),
        radix: 16,
      ),
  ];
  final digest = sha1.convert([
    ...namespace,
    ...utf8.encode('$deviceId/$bootCount'),
  ]);
  final bytes = digest.bytes.sublist(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
