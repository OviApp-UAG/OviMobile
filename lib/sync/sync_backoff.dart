/// Esperas entre reintentos de sincronización (reglas 4.4 y ADR-005).
///
/// «Reintentos de red a 5, 15, 60 segundos y después cada 5 minutos con
/// variación, hasta recuperar servicio». Un 429 o un 503 «respetan además
/// `Retry-After` si indica una espera mayor».
library;

import 'dart:math';

/// Esperas fijas de los tres primeros reintentos.
const List<Duration> syncRetrySteps = [
  Duration(seconds: 5),
  Duration(seconds: 15),
  Duration(seconds: 60),
];

/// Espera de los reintentos siguientes, antes de aplicar la variación.
const Duration syncRetryCeiling = Duration(minutes: 5);

/// Variación máxima de la espera de 5 minutos, hacia arriba o hacia abajo.
///
/// El SRS pide «variación» y no fija cuánta: se usa ±10 % (entre 4:30 y
/// 5:30) para que varios teléfonos no reintenten en el mismo instante.
const double syncRetryJitter = 0.10;

/// Espera antes del reintento número [attempt] (el primero es 1).
///
/// [retryAfter] es lo que pidió el servidor, si lo pidió; solo alarga la
/// espera, nunca la acorta. [random] se sustituye en pruebas.
Duration syncRetryDelay(int attempt, {Duration? retryAfter, Random? random}) {
  if (attempt < 1) {
    throw ArgumentError.value(attempt, 'attempt', 'El primero es 1');
  }
  Duration base;
  if (attempt <= syncRetrySteps.length) {
    base = syncRetrySteps[attempt - 1];
  } else {
    final unit = (random ?? Random()).nextDouble() * 2 - 1;
    base = Duration(
      milliseconds:
          (syncRetryCeiling.inMilliseconds * (1 + unit * syncRetryJitter))
              .round(),
    );
  }
  // ADR-005: se respeta lo que pide el servidor «si indica una espera
  // mayor», sin recortarlo.
  return retryAfter != null && retryAfter > base ? retryAfter : base;
}

/// Interpreta el encabezado `Retry-After` (RFC 9110): segundos enteros o una
/// fecha HTTP. Devuelve `null` si falta, no se entiende, ya pasó o pide más
/// de diez años.
///
/// La forma de fecha se compara con [now]: quien llama debe pasar la hora
/// del servidor (encabezado `Date` de la misma respuesta) cuando la tenga,
/// para no depender del reloj del teléfono.
Duration? parseRetryAfter(String? header, {required DateTime now}) {
  final text = header?.trim();
  if (text == null || text.isEmpty) return null;
  if (_seconds.hasMatch(text)) {
    final seconds = int.tryParse(text);
    // Un número que no cabe en un entero no es una espera utilizable.
    if (seconds == null || seconds == 0 || seconds > _maxSeconds) return null;
    return Duration(seconds: seconds);
  }
  final date = parseHttpDate(text);
  if (date == null) return null;
  final wait = date.difference(now.toUtc());
  return wait > Duration.zero && wait.inSeconds <= _maxSeconds ? wait : null;
}

final RegExp _seconds = RegExp(r'^\d+$');

/// Mayor número de segundos que se acepta: diez años. Más que eso no es una
/// espera, es un encabezado dañado.
const int _maxSeconds = 10 * 365 * 24 * 60 * 60;

/// Fecha HTTP en el formato preferido (IMF-fixdate), por ejemplo
/// `Sun, 06 Nov 1994 08:49:37 GMT`. Los formatos obsoletos no se aceptan.
final RegExp _imfFixdate = RegExp(
  r'^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun), (\d{2}) '
  r'(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) (\d{4}) '
  r'(\d{2}):(\d{2}):(\d{2}) GMT$',
);

const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Interpreta una fecha HTTP en formato IMF-fixdate, o devuelve `null`.
DateTime? parseHttpDate(String? text) {
  if (text == null) return null;
  final match = _imfFixdate.firstMatch(text.trim());
  if (match == null) return null;
  final day = int.parse(match.group(1)!);
  final month = _months.indexOf(match.group(2)!) + 1;
  final year = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final second = int.parse(match.group(6)!);
  if (hour > 23 || minute > 59 || second > 60) return null;
  final date = DateTime.utc(year, month, day, hour, minute, second);
  // `DateTime.utc` acepta días inexistentes y los desborda al mes siguiente.
  return date.day == day && date.month == month ? date : null;
}
