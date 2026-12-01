/// Corte mensual de las reglas de negocio 3.3.
///
/// «Mes calendario y zona America/Mexico_City en esta versión». El mes
/// termina antes de las 00:00 del primer día del mes siguiente.
library;

/// Desfase de America/Mexico_City respecto de UTC.
///
/// La zona no aplica horario de verano desde octubre de 2022, así que el
/// desfase es fijo. La máquina de Dart no trae base de zonas horarias: si
/// la zona volviera a cambiar habría que actualizar este valor.
const Duration mexicoCityOffset = Duration(hours: -6);

/// Primer corte mensual posterior a [instant]: las 00:00 del primer día del
/// mes siguiente en America/Mexico_City, como instante UTC.
DateTime nextMonthlyCutoff(DateTime instant) {
  final local = instant.toUtc().add(mexicoCityOffset);
  return DateTime.utc(local.year, local.month + 1).subtract(mexicoCityOffset);
}

/// Corte mensual que queda dentro de la ventana, o `null` si no hay ninguno.
///
/// Un instante anterior al corte pertenece al mes que termina y uno igual o
/// posterior, al mes nuevo: la ventana lo cruza cuando empieza antes del
/// corte y termina en él o después.
DateTime? monthlyCutoffWithin(DateTime earliest, DateTime latest) {
  final cutoff = nextMonthlyCutoff(earliest);
  return latest.toUtc().isBefore(cutoff) ? null : cutoff;
}
