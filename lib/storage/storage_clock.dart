import 'dart:convert';

/// Fuente de la hora para las marcas locales; se sustituye en pruebas.
typedef StorageClock = DateTime Function();

/// Hora actual en UTC.
DateTime utcNow() => DateTime.now().toUtc();

/// Instante en UTC con formato RFC 3339 (por ejemplo,
/// `2026-11-19T18:00:00.000Z`).
String formatInstant(DateTime instant) => instant.toUtc().toIso8601String();

/// Interpreta un instante guardado con [formatInstant].
DateTime parseInstant(String text) => DateTime.parse(text).toUtc();

/// Decodifica un objeto JSON guardado como TEXT.
Map<String, Object?> decodeJsonObject(String text) =>
    (jsonDecode(text) as Map).cast<String, Object?>();
