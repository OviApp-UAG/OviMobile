/// Validación y normalización de los datos de un animal (MOB-010).
///
/// Los límites son los de `CONTRATOS_API.md` 1.6.2.B («Fecha», «PesoKg»,
/// Motivo) y 1.6.2.D (folio, edad estimada) y los de REGLAS_DE_NEGOCIO 5.1.
/// El servidor es la autoridad: la validación local solo evita envíos que el
/// contrato ya rechaza y no agrega reglas propias.
library;

/// Mensaje del folio con formato inválido. Es el mismo que usa la captura de
/// partos (MOB-015) para que la regla se explique igual en toda la app.
const String folioFormatMessage =
    'Folio: usa de 1 a 20 letras, dígitos, guiones o guiones bajos.';

/// Folio de 1 a 20 caracteres: letras, dígitos, guion o guion bajo.
final RegExp folioPattern = RegExp(r'^[A-Za-z0-9_-]{1,20}$');

/// Recorta los espacios del borde del folio y conserva el resto tal cual,
/// incluidos los ceros a la izquierda y las mayúsculas. Nunca lo convierte a
/// número.
String trimFolio(String folio) => folio.trim();

/// Forma del folio solo para comparar: recortado y sin distinguir
/// mayúsculas. No se envía ni se muestra; el valor capturado se conserva.
String normalizeFolio(String folio) => folio.trim().toUpperCase();

/// Indica si [folio], ya recortado, cumple el formato del contrato.
bool isValidFolio(String folio) => folioPattern.hasMatch(trimFolio(folio));

/// Límites del tipo Motivo (1.6.2.B): de 10 a 1,000 caracteres Unicode,
/// sin espacios de borde.
abstract final class ReasonLimits {
  static const int min = 10;
  static const int max = 1000;
}

/// Problema de un motivo, o `null` si es válido. Se cuenta en puntos de
/// código Unicode, no en unidades UTF-16.
String? reasonProblem(String reason) {
  final trimmed = reason.trim();
  if (trimmed.isEmpty) {
    return 'Escribe el motivo.';
  }
  final length = trimmed.runes.length;
  if (length < ReasonLimits.min) {
    return 'El motivo necesita al menos ${ReasonLimits.min} caracteres.';
  }
  if (length > ReasonLimits.max) {
    return 'El motivo admite como máximo 1,000 caracteres.';
  }
  return null;
}

/// Fecha calendario `AAAA-MM-DD` sin hora ni zona (tipo Fecha).
final class CalendarDate implements Comparable<CalendarDate> {
  const CalendarDate(this.year, this.month, this.day);

  final int year;
  final int month;
  final int day;

  /// Fecha local de [moment], sin convertirla a otra zona.
  factory CalendarDate.fromDateTime(DateTime moment) =>
      CalendarDate(moment.year, moment.month, moment.day);

  /// Lee una cadena `AAAA-MM-DD` que sea una fecha existente del calendario.
  /// Devuelve `null` en cualquier otro caso (30 de febrero, mes 13, espacios,
  /// otro formato).
  static CalendarDate? tryParse(Object? value) {
    if (value is! String) {
      return null;
    }
    final match = _pattern.firstMatch(value);
    if (match == null) {
      return null;
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (year < 1 || month < 1 || month > 12 || day < 1) {
      return null;
    }
    if (day > _daysInMonth(year, month)) {
      return null;
    }
    return CalendarDate(year, month, day);
  }

  static final RegExp _pattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  static int _daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  /// Fecha como la escribe el contrato: `AAAA-MM-DD`.
  String toWire() =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';

  /// Medianoche local de esta fecha, solo para darle formato en pantalla.
  DateTime toLocalDateTime() => DateTime(year, month, day);

  bool isAfter(CalendarDate other) => compareTo(other) > 0;
  bool isBefore(CalendarDate other) => compareTo(other) < 0;

  @override
  int compareTo(CalendarDate other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) =>
      other is CalendarDate &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => toWire();
}

/// Lee una fecha capturada de un hecho real: `AAAA-MM-DD`, existente y no
/// posterior a [today]. Devuelve el problema o `null` si es válida.
String? pastDateProblem(String text, CalendarDate today) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    return 'Escribe la fecha.';
  }
  final date = CalendarDate.tryParse(trimmed);
  if (date == null) {
    return 'Escribe una fecha existente con el formato AAAA-MM-DD, por '
        'ejemplo 2026-03-15.';
  }
  if (date.isAfter(today)) {
    return 'La fecha no puede ser posterior a hoy.';
  }
  return null;
}

/// Peso en kilogramos del tipo PesoKg: de 0.01 a 9,999.99 con hasta dos
/// decimales. Se guarda en centésimas para no perder precisión.
final class WeightKg {
  const WeightKg._(this.hundredths);

  /// Peso en centésimas de kilogramo.
  final int hundredths;

  static const int minHundredths = 1;
  static const int maxHundredths = 999999;

  /// Lee el peso capturado. Acepta punto o coma decimal; no acepta
  /// separadores de miles, signos ni más de dos decimales.
  static WeightKg? tryParse(String text) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) {
      return null;
    }
    final whole = int.parse(match.group(1)!);
    final decimals = (match.group(2) ?? '').padRight(2, '0');
    final hundredths = whole * 100 + int.parse(decimals);
    if (hundredths < minHundredths || hundredths > maxHundredths) {
      return null;
    }
    return WeightKg._(hundredths);
  }

  /// Lee un PesoKg de una respuesta JSON. Devuelve `null` si no es un número
  /// finito dentro del intervalo con hasta dos decimales.
  static WeightKg? fromJson(Object? value) {
    if (value is! num || !value.isFinite) {
      return null;
    }
    final hundredths = (value * 100).round();
    if ((value * 100 - hundredths).abs() > 1e-6 ||
        hundredths < minHundredths ||
        hundredths > maxHundredths) {
      return null;
    }
    return WeightKg._(hundredths);
  }

  static final RegExp _pattern = RegExp(r'^(\d{1,4})(?:[.,](\d{1,2}))?$');

  /// Número JSON con punto decimal, como lo pide ADR-008.
  num toJson() => hundredths % 100 == 0 ? hundredths ~/ 100 : hundredths / 100;

  /// Texto para mostrar, con punto decimal y dos decimales.
  String format() =>
      '${hundredths ~/ 100}.${(hundredths % 100).toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is WeightKg && other.hundredths == hundredths;

  @override
  int get hashCode => hundredths.hashCode;
}

/// Problema del peso capturado, o `null` si es válido.
String? weightProblem(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    return 'Escribe el peso en kilogramos.';
  }
  if (WeightKg.tryParse(trimmed) == null) {
    return 'Escribe un peso de 0.01 a 9999.99 kg con hasta dos decimales, '
        'sin separador de miles.';
  }
  return null;
}

/// Entero no negativo de años (EnteroNoNegativo de 1.6.2.B).
const int maxAgeYears = 2147483647;

/// Lee un entero escrito solo con dígitos, sin signo. `null` si no lo es o
/// si excede [max].
int? parseCount(String text, {required int max}) {
  final trimmed = text.trim();
  if (!RegExp(r'^\d{1,10}$').hasMatch(trimmed)) {
    return null;
  }
  final value = int.parse(trimmed);
  return value > max ? null : value;
}

/// Edad cumplida en años y meses entre [from] y [to]. Devuelve `null` si
/// [to] es anterior a [from].
({int years, int months})? elapsedYearsMonths(
  CalendarDate from,
  CalendarDate to,
) {
  if (to.isBefore(from)) {
    return null;
  }
  var months = (to.year - from.year) * 12 + (to.month - from.month);
  if (to.day < from.day) {
    months -= 1;
  }
  return (years: months ~/ 12, months: months % 12);
}
