/// Textos de la interfaz de transferencias (MOB-037), en español de México.
///
/// Sin identificadores, códigos de excepción ni términos de
/// infraestructura (REQUERIMIENTOS, «Usabilidad»).
library;

import '../../api/user_messages.dart';
import '../animals/animal_fields.dart' show CalendarDate;
import 'transfer_service.dart';

const String transfersEntryLabel = 'Transferencias entre ranchos';
const String transfersTitle = 'Transferencias';
const String prepareTransferLabel = 'Preparar transferencia';
const String outgoingSectionTitle = 'Salen de este rancho';
const String incomingSectionTitle = 'Llegan a este rancho';

/// Una propuesta pendiente no saca animales del inventario (7.4) ni hace
/// dueño a nadie: la pertenencia cambia solo con la aceptación.
const String pendingKeepsInventoryText =
    'Mientras la transferencia no se acepte, los animales siguen en el '
    'inventario del rancho de origen y su dueño no cambia. Una propuesta '
    'pendiente o una reserva no hace dueño a nadie; la falta de respuesta '
    'tampoco cuenta como recepción.';

/// Límites de historia que viajan con el animal (7.4 y DOC-002 1.6.9).
const String historyLimitsText =
    'El rancho que recibe consulta solo el historial del animal necesario '
    'para su manejo y su genealogía, sin datos personales ni financieros '
    'del otro rancho. El rancho que entrega conserva su copia del historial '
    'hasta la fecha de salida, sin lo que ocurra después.';

/// Aviso sanitario y de trámites (7.4): la transferencia no certifica nada.
const String sanitaryNoticeText =
    'Registrar la transferencia no expide un certificado de movilización, '
    'no confirma cumplimiento sanitario y no sustituye trámites ante la '
    'autoridad. Reconocer un aviso no certifica que el animal esté libre de '
    'retiro.';

/// Aceptación parcial: el contrato no la admite en una sola propuesta.
const String wholeLotText =
    'La aceptación es del lote completo. Para recibir solo algunos '
    'animales, rechaza esta propuesta y pide al rancho de origen una lista '
    'reducida.';

/// Mensaje de un conflicto de una escritura.
UserMessage transferConflictMessage(TransferConflictKind kind) =>
    switch (kind) {
      TransferConflictKind.folio => const UserMessage(
        title: 'Un folio que escribiste ya está ocupado en tu rancho.',
        action:
            'Elige otro folio para el animal marcado. No se transfirió '
            'ningún animal del lote.',
      ),
      TransferConflictKind.version => const UserMessage(
        title: 'La transferencia o alguno de sus animales cambió.',
        action:
            'No se aplicó nada. Vuelve a cargar la transferencia y revisa '
            'el resumen antes de intentar de nuevo.',
      ),
      TransferConflictKind.state => const UserMessage(
        title: 'El estado de la transferencia ya no admite esta acción.',
        action:
            'No se aplicó nada. Vuelve a cargarla para ver su estado actual.',
      ),
      TransferConflictKind.idempotency => const UserMessage(
        title: 'Esta operación ya se había enviado antes con otros datos.',
        action:
            'Los datos nuevos no se guardaron. Vuelve a cargar la '
            'transferencia para ver lo que quedó registrado.',
      ),
    };

const List<String> _months = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// «17 de noviembre de 2026».
String formatTransferDate(CalendarDate date) =>
    '${date.day} de ${_months[date.month - 1]} de ${date.year}';

/// Desfase de America/Mexico_City: UTC−6 todo el año (sin horario de
/// verano desde 2022).
const Duration _mexicoCity = Duration(hours: -6);

/// Fecha de hoy en America/Mexico_City según el reloj del teléfono.
CalendarDate transferToday(DateTime now) =>
    CalendarDate.fromDateTime(now.toUtc().add(_mexicoCity));

/// Instante en hora de la Ciudad de México: «17 de noviembre de 2026,
/// 12:00».
String formatTransferInstant(DateTime instant) {
  final local = instant.toUtc().add(_mexicoCity);
  final minutes = local.minute.toString().padLeft(2, '0');
  return '${formatTransferDate(CalendarDate.fromDateTime(local))}, '
      '${local.hour}:$minutes';
}
