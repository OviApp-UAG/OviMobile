/// Textos de «Pendientes del rancho» (MOB-018), en español de México.
///
/// Dicen lo que se sabe: una escritura en duda nunca se describe como «no
/// se guardó», y una captura en revisión nunca como crías del inventario.
library;

import '../../ui/status_views.dart';
import '../animals/animal_display.dart';
import 'pending_review_models.dart';
import 'pending_review_service.dart';

/// Título de la pantalla y de su entrada en «Cuenta y rancho».
const String pendingReviewsTitle = 'Pendientes del rancho';

/// Etiqueta de la acción que retoma una escritura sin resultado.
const String consultResultAction = 'Consultar resultado';

/// Etiqueta de la acción que repite un envío que el servidor no procesó.
const String retrySendAction = 'Reintentar el envío';

/// Etiqueta de la acción de adjuntar una fotografía.
const String attachPhotoAction = 'Adjuntar fotografía';

/// Aviso cuando la aplicación no tiene de dónde tomar una fotografía.
const String noPhotoSourceTitle =
    'Esta versión todavía no puede tomar ni elegir fotografías.';
const String noPhotoSourceMessage =
    'Los registros conservan sus datos y siguen marcados como pendientes. '
    'Cuando la aplicación pueda usar la cámara o la galería, la fotografía '
    'se adjuntará al mismo registro, sin capturarlo de nuevo.';

/// Cómo se nombra una captura en los avisos, sin identificadores internos.
String captureLabel(DuplicateReview review) {
  final date = review.capture.effectiveDate;
  return date == null
      ? 'la captura de parto recibida el '
            '${formatInstantDate(review.capture.receivedAt)}'
      : 'la captura del parto del ${formatCalendarDate(date)}';
}

/// Texto de la base de la coincidencia.
String matchBasisText(String? code) => switch (code) {
  'PREGNANCY' => 'Las dos capturas son de la misma madre y la misma gestación.',
  'MOTHER_DATE' =>
    'Las dos capturas son de la misma madre y la misma fecha de parto.',
  _ => 'Las dos capturas coinciden en la madre.',
};

/// Texto de quién revisa los posibles duplicados cuando no es esta cuenta.
///
/// [institutional] es `true` si el rancho está afiliado, `false` si es
/// independiente y `null` si no se pudo saber.
({String title, String message}) whoReviewsDuplicates(bool? institutional) =>
    switch (institutional) {
      true => (
        title:
            'En este rancho los posibles duplicados los resuelve la '
            'asociación.',
        message:
            'El rancho está afiliado: una captura de parto que coincide con '
            'otra ya recibida la revisa el administrador o el técnico de la '
            'asociación. Mientras tanto se conserva y sus crías no entran al '
            'inventario. Aquí no se resuelve.',
      ),
      false => (
        title: 'Tu cuenta no revisa posibles duplicados en este rancho.',
        message:
            'En un rancho independiente los resuelve un dueño con esa '
            'facultad. Mientras tanto la captura se conserva y sus crías no '
            'entran al inventario.',
      ),
      null => (
        title: 'Tu cuenta no revisa posibles duplicados en este rancho.',
        message:
            'En un rancho afiliado los resuelve la asociación; en uno '
            'independiente, un dueño con esa facultad. Mientras tanto la '
            'captura se conserva y sus crías no entran al inventario.',
      ),
    };

/// Aviso que describe el resultado de una escritura.
typedef OutcomeNotice = ({
  StatusKind kind,
  String title,
  String message,
  String? supportReference,
});

/// Describe [result] para la persona. Nunca afirma más de lo que se sabe.
///
/// [stillInDoubt] dice que la escritura se conserva en duda después de este
/// resultado. Entonces una respuesta que habla solo del reenvío (401, 403,
/// 404 o 429 tras un 404 del acuse) no se presenta como «no se procesó» ni
/// como rechazo: sigue sin saberse qué pasó con el primer envío (ADR-005;
/// REGLAS 4.1: «una interrupción no se interpreta como rechazo ni
/// aprobación»).
OutcomeNotice describeReviewOutcome(
  ReviewWrite write,
  ReviewWriteResult result, {
  bool stillInDoubt = false,
}) {
  final isUpload = write is EvidenceUpload;
  switch (result) {
    case ResolutionApplied(:final review):
      if (review == null) {
        return (
          kind: StatusKind.success,
          title: 'El servidor confirmó tu decisión sobre ${write.label}.',
          message:
              'No hace falta decidir otra vez. La lista muestra cómo quedó.',
          supportReference: null,
        );
      }
      if (review.resolution?.decision == DuplicateDecision.linkDuplicate) {
        return (
          kind: StatusKind.success,
          title: 'La captura quedó enlazada como duplicado.',
          message:
              'El primer parto se conserva sin cambios y no se agregó ninguna '
              'cría al inventario. Los dos envíos y tu motivo quedan en el '
              'historial.',
          supportReference: null,
        );
      }
      if (review.admittedBirthId == null) {
        return (
          kind: StatusKind.info,
          title: 'Tu decisión quedó registrada: son partos distintos.',
          message:
              'La captura todavía necesita la revisión de la asociación. '
              'Hasta entonces sus crías no entran al inventario.',
          supportReference: null,
        );
      }
      return (
        kind: StatusKind.success,
        title: 'El segundo parto se admitió.',
        message: review.admittedAwaitingEvidence
            ? 'Sus crías ya están en el inventario, una sola vez. Al parto '
                  'le falta la fotografía: puedes adjuntarla al mismo '
                  'registro.'
            : 'Sus crías ya están en el inventario, una sola vez. El primer '
                  'parto se conserva sin cambios.',
        supportReference: null,
      );
    case EvidenceStored():
      return (
        kind: StatusKind.success,
        title: 'La fotografía quedó guardada en ${write.label}.',
        message:
            'Es el mismo registro: no se creó ningún animal ni parto. El '
            'servidor vuelve a calcular qué le falta.',
        supportReference: null,
      );
    case ReviewWriteRejected(
      :final fieldErrors,
      :final general,
      :final supportReference,
    ):
      final lines = [...general, ...fieldErrors.values];
      return (
        kind: StatusKind.error,
        title: isUpload
            ? 'El servidor no aceptó la fotografía.'
            : 'El servidor no aceptó la decisión.',
        message: lines.isEmpty
            ? 'Revisa los datos e intenta de nuevo.'
            : lines.join(' '),
        supportReference: supportReference,
      );
    case ReviewWriteFailed(
      :final kind,
      :final message,
      :final supportReference,
    ):
      final detail = '${message.title} ${message.action}';
      if (stillInDoubt &&
          (kind == ReviewFailureKind.notProcessed ||
              kind == ReviewFailureKind.rejected)) {
        return (
          kind: StatusKind.warning,
          title: isUpload
              ? 'No sabemos si la fotografía de ${write.label} llegó al '
                    'servidor.'
              : 'No sabemos si tu decisión sobre ${write.label} quedó '
                    'registrada.',
          message: isUpload
              ? '$detail Eso responde al reenvío, no dice qué pasó con el '
                    'primer envío. Toca «$consultResultAction» antes de '
                    'adjuntarla otra vez.'
              : '$detail Eso responde al reenvío, no dice qué pasó con el '
                    'primer envío. No decidas otra vez: toca '
                    '«$consultResultAction».',
          supportReference: supportReference,
        );
      }
      return switch (kind) {
        ReviewFailureKind.outcomeUnknown => (
          kind: StatusKind.warning,
          title: isUpload
              ? 'No sabemos si la fotografía de ${write.label} llegó al '
                    'servidor.'
              : 'No sabemos si tu decisión sobre ${write.label} quedó '
                    'registrada.',
          message: isUpload
              ? '$detail El registro es el mismo y conserva sus datos. Toca '
                    '«$consultResultAction» antes de adjuntarla otra vez.'
              : '$detail No decidas otra vez: toca «$consultResultAction» '
                    'para preguntarle al servidor.',
          supportReference: supportReference,
        ),
        ReviewFailureKind.notProcessed => (
          kind: StatusKind.warning,
          title: isUpload
              ? 'El servidor todavía no procesó la fotografía de '
                    '${write.label}.'
              : 'El servidor todavía no procesó tu decisión sobre '
                    '${write.label}.',
          message: isUpload
              ? '$detail La fotografía se conserva en el teléfono: toca '
                    '«$retrySendAction» para repetir el mismo envío.'
              : '$detail Tu decisión y su motivo se conservan en el '
                    'teléfono: toca «$retrySendAction» para repetir el mismo '
                    'envío.',
          supportReference: supportReference,
        ),
        ReviewFailureKind.resultUnavailable => (
          kind: StatusKind.warning,
          title: 'No se pudo consultar el resultado.',
          message: '$detail No se envió nada de nuevo.',
          supportReference: supportReference,
        ),
        ReviewFailureKind.notSent ||
        ReviewFailureKind.rejected ||
        ReviewFailureKind.underReview ||
        ReviewFailureKind.settledByReceipt ||
        ReviewFailureKind.photoNeeded => (
          kind: kind == ReviewFailureKind.underReview
              ? StatusKind.info
              : StatusKind.error,
          title: message.title,
          message: message.action,
          supportReference: supportReference,
        ),
      };
  }
}
