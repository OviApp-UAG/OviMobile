/// Textos de MOB-023, en español de México.
///
/// 10.2: «Los mensajes indican qué ocurrió, si se guardó y qué hacer». Aquí
/// no aparecen códigos de error ni identificadores.
library;

import 'conflict_kinds.dart';
import 'conflict_models.dart';
import 'conflict_policy.dart';

/// Nombre visible del tipo de captura de [record].
String conflictKindLabel(ConflictRecord record) =>
    record.kind?.label ?? 'Captura';

/// Qué ocurrió con la captura.
String conflictCauseTitle(ConflictCause cause) => switch (cause) {
  ConflictCause.version => 'Alguien más cambió este registro antes.',
  ConflictCause.state =>
    'El estado actual del registro no admite esta captura.',
  ConflictCause.folio => 'El folio ya está ocupado en este rancho.',
  ConflictCause.idempotency =>
    'El servidor ya tenía otra captura con esta misma identidad.',
  ConflictCause.otherConflict =>
    'El servidor encontró un conflicto con esta captura.',
  ConflictCause.validation => 'El servidor rechazó esta captura por sus datos.',
  ConflictCause.denied =>
    'El servidor rechazó esta captura: no estaba autorizada.',
  ConflictCause.otherRejection => 'El servidor rechazó esta captura.',
};

/// Qué significa para lo capturado.
String conflictCauseExplanation(ConflictCause cause) => switch (cause) {
  ConflictCause.version =>
    'Tu captura se hizo sobre una versión anterior. No se aplicó y no '
        'reemplazó el cambio de la otra persona. Sigue guardada en este '
        'teléfono.',
  ConflictCause.state =>
    'No se aplicó. Sigue guardada en este teléfono y no se vuelve a enviar '
        'sola.',
  ConflictCause.folio =>
    'No se dio de alta. Tu captura sigue guardada en este teléfono; hace '
        'falta elegir otro folio.',
  ConflictCause.idempotency =>
    'Se conserva el primer resultado que el servidor registró. Esta '
        'captura sigue guardada en este teléfono para revisarla.',
  ConflictCause.otherConflict =>
    'No se aplicó. Sigue guardada en este teléfono y no se vuelve a enviar '
        'sola.',
  ConflictCause.validation || ConflictCause.otherRejection =>
    'No se aplicó y no se vuelve a enviar sola: enviarla igual daría el '
        'mismo resultado. Sigue guardada en este teléfono.',
  ConflictCause.denied =>
    'No se aplicó y no se vuelve a enviar sola. Sigue guardada en este '
        'teléfono.',
};

/// Estado breve para la lista.
String conflictStageLabel(ConflictRecord record) => switch (record.stage) {
  ConflictStage.open => record.cause.isRejection ? 'Rechazada' : 'En conflicto',
  ConflictStage.inDoubt => 'Resolución por comprobar',
  ConflictStage.onTheWay => switch (record.followUp!.status) {
    ConflictFollowUpStatus.underReview => 'Resolución en revisión',
    ConflictFollowUpStatus.evidencePending =>
      'Resolución aplicada; falta evidencia',
    _ => 'Resolución guardada en este teléfono',
  },
  ConflictStage.replaced => 'Sustituida por otro intento',
  ConflictStage.resolved => 'Resuelta',
};

/// Qué pasó con la captura que sustituye a esta.
({String title, String message}) conflictFollowUpMessage(
  ConflictFollowUpStatus status,
) => switch (status) {
  ConflictFollowUpStatus.savedOnDevice => (
    title: 'Ya guardaste una captura que sustituye a esta.',
    message:
        'Está guardada en este teléfono y todavía no tiene respuesta del '
        'servidor. No hace falta repetirla.',
  ),
  ConflictFollowUpStatus.underReview => (
    title: 'La captura que sustituye a esta está en revisión.',
    message:
        'El servidor la recibió y alguien más debe revisarla. Todavía no '
        'se aplica.',
  ),
  ConflictFollowUpStatus.evidencePending => (
    title: 'La captura que sustituye a esta se aplicó.',
    message: 'El servidor la aceptó y espera su evidencia.',
  ),
  ConflictFollowUpStatus.confirmed => (
    title: 'Este conflicto quedó resuelto.',
    message:
        'El servidor confirmó la captura que sustituye a esta. La captura '
        'original se conserva sin cambios en este teléfono.',
  ),
  ConflictFollowUpStatus.conflict => (
    title: 'La captura que sustituía a esta volvió a chocar.',
    message:
        'El registro cambió otra vez. Revisa el intento más reciente en la '
        'lista: esta captura se conserva sin cambios.',
  ),
  ConflictFollowUpStatus.rejected => (
    title: 'La captura que sustituía a esta fue rechazada.',
    message:
        'Revisa el intento más reciente en la lista: esta captura se '
        'conserva sin cambios.',
  ),
  ConflictFollowUpStatus.inDoubt => (
    title: 'No se pudo comprobar si la resolución quedó guardada.',
    message:
        'Para no guardarla dos veces, no se ofrece resolver de nuevo hasta '
        'poder comprobarlo. Toca «Revisar de nuevo». Nada se borró.',
  ),
};

/// Por qué no se ofrece confirmar la captura y qué sigue.
({String title, String message}) conflictBlockMessage(
  ConflictBlock block,
  ConflictRecord record,
) {
  final kind = conflictKindLabel(record).toLowerCase();
  return switch (block) {
    ConflictBlock.none => (title: '', message: ''),
    ConflictBlock.alreadyAnswered => conflictFollowUpMessage(
      record.followUp?.status ?? ConflictFollowUpStatus.savedOnDevice,
    ),
    ConflictBlock.resolutionInDoubt => conflictFollowUpMessage(
      ConflictFollowUpStatus.inDoubt,
    ),
    ConflictBlock.rejection => (
      title: 'Esta captura no se puede volver a enviar igual.',
      message:
          'Hay que corregir sus datos y capturarla de nuevo desde su '
          'formulario. Lo que capturaste sigue aquí para consultarlo.',
    ),
    ConflictBlock.stateConflict => (
      title: 'Revisa el estado del registro.',
      message:
          'Mientras el registro siga en ese estado, enviar la misma '
          'captura daría el mismo resultado. Si corresponde, corrígela y '
          'captúrala de nuevo desde su formulario.',
    ),
    ConflictBlock.folioConflict => (
      title: 'Elige otro folio.',
      message:
          'El alta necesita un folio distinto. Corrígelo y captúrala de '
          'nuevo desde su formulario.',
    ),
    ConflictBlock.idempotency => (
      title: 'Esta captura necesita revisión de soporte.',
      message:
          'El servidor conservó su primer resultado. No la vuelvas a '
          'capturar hasta revisarla con quien administra el rancho.',
    ),
    ConflictBlock.unknownCause => (
      title: 'Esta versión de la aplicación no sabe resolver este caso.',
      message:
          'Tu captura sigue guardada. Avisa a quien administra el rancho '
          'o a soporte.',
    ),
    ConflictBlock.unknownKind => (
      title: 'Esta versión de la aplicación no conoce este tipo de captura.',
      message:
          'No se muestran sus valores ni se ofrece resolverla. Sigue '
          'guardada en este teléfono; actualiza la aplicación.',
    ),
    ConflictBlock.notVersioned => (
      title: 'Esta captura no se resuelve confirmando una versión.',
      message:
          'Es un registro nuevo, no un cambio a un dato que ya existía. Tu '
          'captura sigue guardada en este teléfono y no se envía de nuevo.',
    ),
    ConflictBlock.protectedAssociation => (
      title: 'Este conflicto no se resuelve desde el teléfono.',
      message:
          record.kind?.routeNote ??
          'Es un dato protegido: sigue su ruta de corrección con la '
              'asociación.',
    ),
    ConflictBlock.protectedVeterinary => (
      title: 'Este conflicto requiere valoración veterinaria.',
      message:
          record.kind?.routeNote ??
          'No se resuelve desde esta pantalla. Tu captura sigue guardada.',
    ),
    ConflictBlock.notOwner => (
      title: 'Resolver este conflicto corresponde al dueño del rancho.',
      message:
          'Desde tu cuenta no se puede resolver. Tu captura de $kind sigue '
          'guardada en este teléfono y no se envía de nuevo.',
    ),
    ConflictBlock.missingGrant => (
      title: 'Tu acceso en este rancho no incluye capturar este registro.',
      message:
          'Sin ese permiso no puedes confirmar la captura. Sigue guardada '
          'en este teléfono.',
    ),
    ConflictBlock.currentNotLoaded => (
      title: 'Primero consulta el valor vigente.',
      message:
          'Antes de confirmar hay que ver cómo quedó el registro en el '
          'servidor.',
    ),
    ConflictBlock.currentNotVisible => (
      title: 'Ya no puedes consultar este registro.',
      message:
          'Por eso no se muestra su valor vigente ni se ofrece resolver '
          'el conflicto. Tu captura sigue guardada en este teléfono.',
    ),
    ConflictBlock.currentUnavailable => (
      title: 'No se pudo consultar el valor vigente.',
      message:
          'Sin verlo no se confirma nada. Intenta de nuevo cuando haya '
          'conexión; tu captura sigue guardada.',
    ),
    ConflictBlock.captureNotAllowedHere => (
      title: 'Este teléfono no puede guardar capturas de este tipo ahora.',
      message:
          'La autorización para trabajar sin conexión no lo incluye. No '
          'se guardó nada nuevo.',
    ),
    ConflictBlock.outOfScope => (
      title: 'Esta captura es de otra cuenta o de otro rancho.',
      message: 'Vuelve a la lista del rancho activo.',
    ),
  };
}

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

final RegExp _day = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Fecha `AAAA-MM-DD` como «18 de noviembre de 2026», o `null` si no lo es.
String? formatConflictDay(String? value) {
  final match = value == null ? null : _day.firstMatch(value);
  if (match == null) return null;
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  return '$day de ${_months[month - 1]} de ${match.group(1)}';
}

/// Desfase de `America/Mexico_City`: UTC−6 todo el año (sin horario de
/// verano desde 2022).
const Duration mexicoCityOffset = Duration(hours: -6);

/// Instante como «18 de noviembre de 2026, 09:05 (hora del centro de
/// México)». La zona siempre se dice (10.1: «zona visible en trámites»).
String formatConflictInstant(DateTime instant) {
  final local = instant.toUtc().add(mexicoCityOffset);
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.day} de ${_months[local.month - 1]} de ${local.year}, '
      '$hour:$minute (hora del centro de México)';
}

/// Etiquetas de los códigos de la ficha que se muestran como valor vigente.
String conflictCurrentValueLabel(String field, String value) => switch (field) {
  'estado_inventario' => switch (value) {
    'ACTIVE' => 'Activo en el rancho',
    'TRANSFER_PENDING' => 'Con traslado pendiente',
    'EXITED' => 'Salió del rancho',
    'MISSING' => 'Extraviado',
    'DEAD' => 'Muerto',
    'SLAUGHTERED' => 'Sacrificado',
    'ANNULLED' => 'Anulado',
    _ => 'Estado no reconocido por esta versión',
  },
  'estado_registro' => switch (value) {
    'COMPLETE' => 'Completo',
    'PROVISIONAL' => 'Provisional',
    'EVIDENCE_PENDING' => 'Pendiente de evidencia',
    'UNDER_REVIEW' => 'En revisión',
    'ANNULLED' => 'Anulado',
    _ => 'Estado no reconocido por esta versión',
  },
  _ => looksLikeIdentifier(value) ? '' : value,
};

/// Nombre visible de un campo de la ficha vigente, o `null` si esta
/// versión no sabe nombrarlo (entonces no se muestra).
String? conflictCurrentFieldLabel(String field) => switch (field) {
  'folio' => 'Folio',
  'estado_inventario' => 'Situación en el inventario',
  'estado_registro' => 'Estado del registro',
  _ => null,
};
