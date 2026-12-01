// Textos de «Pendientes del rancho» (MOB-018): dicen lo que se sabe. Una
// escritura en duda nunca se describe como «no se guardó» y una captura en
// revisión nunca como crías del inventario. Todos los datos son ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_display.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_messages.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';
import 'package:ovimobile/ui/status_views.dart';

import '../../support/pending_review_fakes.dart';

const UserMessage _serviceMessage = UserMessage(
  title: 'Título ficticio del servicio.',
  action: 'Acción ficticia del servicio.',
);

ReviewWriteFailed _failed(ReviewFailureKind kind, {String? reference}) =>
    ReviewWriteFailed(
      kind: kind,
      message: _serviceMessage,
      supportReference: reference,
    );

/// Todo el texto visible de un aviso.
String _allText(OutcomeNotice notice) =>
    '${notice.title} ${notice.message} ${notice.supportReference ?? ''}';

void _expectNoUuid(OutcomeNotice notice) {
  final text = _allText(notice);
  for (final uuid in pendingFixtureUuids) {
    expect(text.contains(uuid), isFalse, reason: uuid);
  }
  expect(
    RegExp(
      r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
      caseSensitive: false,
    ).hasMatch(text),
    isFalse,
    reason: text,
  );
}

void _expectNeverSaysNotSaved(OutcomeNotice notice) {
  final text = _allText(notice).toLowerCase();
  for (final phrase in [
    'no se guardó',
    'no se registró',
    'no quedó registrada',
    'no quedó guardada',
  ]) {
    expect(text.contains(phrase), isFalse, reason: '«$phrase» en «$text»');
  }
}

void main() {
  final resolution = testResolution();
  final upload = testUpload();
  final writes = <String, ReviewWrite>{
    'resolución': resolution,
    'fotografía': upload,
  };

  group('describeReviewOutcome: cada falla en resolución y fotografía', () {
    for (final MapEntry(key: name, value: write) in writes.entries) {
      for (final kind in ReviewFailureKind.values) {
        test('$name, ${kind.name}: no muestra identificadores', () {
          final notice = describeReviewOutcome(
            write,
            _failed(kind, reference: 'req-ficticia-9'),
          );

          _expectNoUuid(notice);
          expect(notice.title, isNotEmpty);
          expect(notice.message, isNotEmpty);
          expect(notice.supportReference, 'req-ficticia-9');
        });
      }

      test('$name, resultado desconocido: no dice que no se guardó y pide '
          'consultar el resultado', () {
        for (final failure in [
          _failed(ReviewFailureKind.outcomeUnknown),
          lostReviewResponse,
        ]) {
          final notice = describeReviewOutcome(write, failure);

          expect(notice.kind, StatusKind.warning);
          expect(notice.title, startsWith('No sabemos si'));
          expect(notice.title, contains(write.label));
          expect(notice.message, contains('«$consultResultAction»'));
          expect(notice.message, contains(failure.message.title));
          _expectNeverSaysNotSaved(notice);
          _expectNoUuid(notice);
        }
      });

      for (final kind in [
        ReviewFailureKind.resultUnavailable,
        ReviewFailureKind.underReview,
      ]) {
        test('$name, ${kind.name}: tampoco dice que no se guardó', () {
          final notice = describeReviewOutcome(write, _failed(kind));
          _expectNeverSaysNotSaved(notice);
        });
      }

      test('$name, consulta no disponible: dice que no se envió de nuevo', () {
        final notice = describeReviewOutcome(
          write,
          _failed(ReviewFailureKind.resultUnavailable),
        );
        expect(notice.kind, StatusKind.warning);
        expect(notice.title, 'No se pudo consultar el resultado.');
        expect(notice.message, contains(_serviceMessage.title));
        expect(notice.message, contains('No se envió nada de nuevo.'));
      });

      test('$name, en revisión: es informativo con el texto del acuse', () {
        final notice = describeReviewOutcome(
          write,
          _failed(ReviewFailureKind.underReview),
        );
        expect(notice.kind, StatusKind.info);
        expect(notice.title, _serviceMessage.title);
        expect(notice.message, _serviceMessage.action);
      });

      for (final kind in [
        ReviewFailureKind.notSent,
        ReviewFailureKind.rejected,
        ReviewFailureKind.settledByReceipt,
        ReviewFailureKind.photoNeeded,
      ]) {
        test('$name, ${kind.name}: error con el texto recibido', () {
          final notice = describeReviewOutcome(write, _failed(kind));
          expect(notice.kind, StatusKind.error);
          expect(notice.title, _serviceMessage.title);
          expect(notice.message, _serviceMessage.action);
        });
      }
    }

    test('no procesada: la resolución se conserva para repetir el mismo '
        'envío', () {
      final notice = describeReviewOutcome(
        resolution,
        _failed(ReviewFailureKind.notProcessed),
      );
      expect(notice.kind, StatusKind.warning);
      expect(
        notice.title,
        'El servidor todavía no procesó tu decisión sobre '
        '${resolution.label}.',
      );
      expect(notice.message, contains(_serviceMessage.title));
      expect(notice.message, contains('«$retrySendAction»'));
      expect(notice.message, contains('repetir el mismo envío'));
      expect(notice.message.contains(consultResultAction), isFalse);
      expect(_allText(notice).contains('Nada cambió'), isFalse);
      _expectNeverSaysNotSaved(notice);
    });

    test(
      'no procesada: la fotografía se conserva para repetir el mismo envío',
      () {
        final notice = describeReviewOutcome(
          upload,
          _failed(ReviewFailureKind.notProcessed),
        );
        expect(notice.kind, StatusKind.warning);
        expect(
          notice.title,
          'El servidor todavía no procesó la fotografía de ${upload.label}.',
        );
        expect(notice.message, contains('«$retrySendAction»'));
        expect(notice.message, contains('repetir el mismo envío'));
        expect(notice.message.contains(consultResultAction), isFalse);
      },
    );

    test('resultado desconocido: la fotografía no pide adjuntarla sin antes '
        'consultar', () {
      final notice = describeReviewOutcome(
        upload,
        _failed(ReviewFailureKind.outcomeUnknown),
      );
      expect(notice.title, contains('fotografía'));
      expect(notice.message, contains('conserva sus datos'));
      expect(notice.message, contains('antes de adjuntarla otra vez'));
    });

    test('resultado desconocido: la resolución pide no decidir otra vez', () {
      final notice = describeReviewOutcome(
        resolution,
        _failed(ReviewFailureKind.outcomeUnknown),
      );
      expect(notice.title, contains('tu decisión'));
      expect(notice.message, contains('No decidas otra vez'));
    });
  });

  group('describeReviewOutcome: el reenvío de una escritura que sigue en '
      'duda', () {
    final expectedTitles = <String, String>{
      'resolución':
          'No sabemos si tu decisión sobre ${resolution.label} quedó '
          'registrada.',
      'fotografía':
          'No sabemos si la fotografía de ${upload.label} llegó al servidor.',
    };

    for (final MapEntry(key: name, value: write) in writes.entries) {
      for (final kind in [
        ReviewFailureKind.notProcessed,
        ReviewFailureKind.rejected,
      ]) {
        test('$name, ${kind.name} con stillInDoubt: sigue sin saberse y pide '
            'consultar el resultado', () {
          final notice = describeReviewOutcome(
            write,
            _failed(kind, reference: 'req-ficticia-7'),
            stillInDoubt: true,
          );

          expect(notice.kind, StatusKind.warning);
          expect(notice.title, expectedTitles[name]);
          expect(notice.message, contains('«$consultResultAction»'));
          expect(notice.message, contains(_serviceMessage.title));
          expect(notice.message.contains(retrySendAction), isFalse);
          final text = _allText(notice).toLowerCase();
          expect(text.contains('no procesó'), isFalse, reason: text);
          expect(text.contains('no aceptó'), isFalse, reason: text);
          expect(notice.supportReference, 'req-ficticia-7');
          _expectNeverSaysNotSaved(notice);
          _expectNoUuid(notice);
        });
      }

      for (final kind in ReviewFailureKind.values.where(
        (kind) =>
            kind != ReviewFailureKind.notProcessed &&
            kind != ReviewFailureKind.rejected,
      )) {
        test('$name, ${kind.name}: stillInDoubt no cambia el aviso', () {
          final failure = _failed(kind, reference: 'req-ficticia-8');
          final plain = describeReviewOutcome(write, failure);
          final inDoubt = describeReviewOutcome(
            write,
            failure,
            stillInDoubt: true,
          );
          expect(inDoubt, plain);
        });
      }

      test('$name: stillInDoubt no cambia los resultados que no son '
          'fallas', () {
        for (final result in <ReviewWriteResult>[
          const ResolutionApplied(confirmedByReceipt: true),
          const EvidenceStored(),
          const ReviewWriteRejected(
            fieldErrors: {'motivo': 'El motivo ficticio es muy corto.'},
            general: [],
          ),
          lostReviewResponse,
        ]) {
          expect(
            describeReviewOutcome(write, result, stillInDoubt: true),
            describeReviewOutcome(write, result),
            reason: '$result',
          );
        }
      });
    }

    test('sin stillInDoubt, un rechazo sigue siendo un error', () {
      final notice = describeReviewOutcome(
        resolution,
        _failed(ReviewFailureKind.rejected),
      );
      expect(notice.kind, StatusKind.error);
      expect(notice.title, _serviceMessage.title);
    });
  });

  group('describeReviewOutcome: resultados aplicados y rechazos', () {
    test('resolución confirmada por el acuse, sin la revisión', () {
      final notice = describeReviewOutcome(
        resolution,
        const ResolutionApplied(confirmedByReceipt: true),
      );
      expect(notice.kind, StatusKind.success);
      expect(notice.title, contains(resolution.label));
      expect(notice.message, contains('No hace falta decidir otra vez'));
      _expectNoUuid(notice);
    });

    test('enlazada como duplicado: no se agregó ninguna cría', () {
      final notice = describeReviewOutcome(
        resolution,
        ResolutionApplied(review: duplicateReview(linkedReviewJson())),
      );
      expect(notice.kind, StatusKind.success);
      expect(notice.title, contains('enlazada como duplicado'));
      expect(notice.message, contains('no se agregó ninguna cría'));
      _expectNoUuid(notice);
    });

    test('admitida con la fotografía pendiente: las crías entran y se menciona '
        'la fotografía', () {
      final review = duplicateReview(admittedReviewJson());
      expect(review.admittedAwaitingEvidence, isTrue);
      final notice = describeReviewOutcome(
        resolution,
        ResolutionApplied(review: review),
      );
      expect(notice.kind, StatusKind.success);
      expect(notice.title, 'El segundo parto se admitió.');
      expect(notice.message, contains('ya están en el inventario'));
      expect(notice.message, contains('fotografía'));
      _expectNoUuid(notice);
    });

    test('admitida sin fotografía pendiente: no menciona la fotografía', () {
      final notice = describeReviewOutcome(
        resolution,
        ResolutionApplied(
          review: duplicateReview(admittedReviewJson(evidencePending: false)),
        ),
      );
      expect(notice.kind, StatusKind.success);
      expect(notice.message, contains('ya están en el inventario'));
      expect(notice.message.contains('fotografía'), isFalse);
      _expectNoUuid(notice);
    });

    test('admitida con revisión institucional pendiente: las crías no entran '
        'al inventario', () {
      final review = duplicateReview(
        duplicateReviewJson(
          version: 2,
          status: 'ADMITTED_DISTINCT',
          institutional: true,
          reviewReason: 'INSTITUTIONAL_REVIEW',
          resolution: resolutionJson(decision: 'ADMIT_DISTINCT'),
        ),
      );
      expect(review.admittedBirthId, isNull);
      final notice = describeReviewOutcome(
        resolution,
        ResolutionApplied(review: review),
      );
      expect(notice.kind, StatusKind.info);
      expect(notice.title, contains('son partos distintos'));
      expect(notice.message, contains('no entran al inventario'));
      expect(notice.message.contains('ya están en el inventario'), isFalse);
      _expectNoUuid(notice);
    });

    test('fotografía guardada: es el mismo registro', () {
      for (final result in const [
        EvidenceStored(),
        EvidenceStored(confirmedByReceipt: true),
      ]) {
        final notice = describeReviewOutcome(upload, result);
        expect(notice.kind, StatusKind.success);
        expect(notice.title, contains(upload.label));
        expect(notice.message, contains('no se creó ningún animal ni parto'));
        _expectNoUuid(notice);
      }
    });

    test('rechazo con incidencias las muestra todas', () {
      const rejected = ReviewWriteRejected(
        fieldErrors: {'motivo': 'El motivo ficticio es muy corto.'},
        general: ['Incidencia general ficticia.'],
        supportReference: 'req-ficticia-2',
      );
      final forResolution = describeReviewOutcome(resolution, rejected);
      expect(forResolution.kind, StatusKind.error);
      expect(forResolution.title, 'El servidor no aceptó la decisión.');
      expect(
        forResolution.message,
        'Incidencia general ficticia. El motivo ficticio es muy corto.',
      );
      expect(forResolution.supportReference, 'req-ficticia-2');

      final forUpload = describeReviewOutcome(upload, rejected);
      expect(forUpload.title, 'El servidor no aceptó la fotografía.');
    });

    test('rechazo sin incidencias pide revisar los datos', () {
      final notice = describeReviewOutcome(
        resolution,
        const ReviewWriteRejected(fieldErrors: {}, general: []),
      );
      expect(notice.message, 'Revisa los datos e intenta de nuevo.');
      expect(notice.supportReference, isNull);
    });
  });

  group('whoReviewsDuplicates', () {
    test('rancho afiliado: la asociación', () {
      final text = whoReviewsDuplicates(true);
      expect(text.title, contains('asociación'));
      expect(text.message, contains('afiliado'));
      expect(text.message, contains('no entran al inventario'));
    });

    test('rancho independiente: un dueño con esa facultad', () {
      final text = whoReviewsDuplicates(false);
      expect(
        text.title,
        'Tu cuenta no revisa posibles duplicados en este '
        'rancho.',
      );
      expect(text.message, contains('independiente'));
      expect(text.message, contains('dueño'));
      expect(text.message.contains('asociación'), isFalse);
      expect(text.message, contains('no entran al inventario'));
    });

    test('afiliación desconocida: menciona los dos caminos', () {
      final text = whoReviewsDuplicates(null);
      expect(
        text.title,
        'Tu cuenta no revisa posibles duplicados en este '
        'rancho.',
      );
      expect(text.message, contains('asociación'));
      expect(text.message, contains('dueño'));
      expect(text.message, contains('no entran al inventario'));
    });
  });

  group('matchBasisText', () {
    test('misma gestación', () {
      expect(matchBasisText('PREGNANCY'), contains('misma gestación'));
    });

    test('misma madre y fecha', () {
      expect(matchBasisText('MOTHER_DATE'), contains('misma fecha de parto'));
    });

    test('base desconocida o ausente: solo la madre', () {
      for (final code in [null, '', 'CODIGO_FICTICIO']) {
        expect(
          matchBasisText(code),
          'Las dos capturas coinciden en la madre.',
          reason: '$code',
        );
      }
    });
  });

  group('captureLabel', () {
    test('con fecha efectiva usa la fecha del parto', () {
      expect(
        captureLabel(duplicateReview()),
        'la captura del parto del 17 de noviembre de 2026',
      );
    });

    test('sin fecha efectiva usa la fecha en que se recibió', () {
      final json = duplicateReviewJson();
      (json['captura']! as Map<String, Object?>)['fecha_efectiva'] = null;
      final review = duplicateReview(json);
      expect(review.capture.effectiveDate, isNull);

      final label = captureLabel(review);

      expect(
        label,
        'la captura de parto recibida el '
        '${formatInstantDate(DateTime.parse('2026-11-18T15:00:00Z'))}',
      );
      expect(label, contains('de noviembre de 2026'));
      for (final uuid in pendingFixtureUuids) {
        expect(label.contains(uuid), isFalse);
      }
    });
  });
}
