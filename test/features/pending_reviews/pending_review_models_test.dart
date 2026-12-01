// Modelos de «Pendientes del rancho» (MOB-018): Motivo, revisiones de
// posible duplicado (forma de API-027), destinos de evidencia, Archivo y
// enumeraciones. Todos los datos son ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_models.dart';

import '../../support/animal_fakes.dart';
import '../../support/pending_review_fakes.dart';

/// Copia profunda (un nivel por bloque) de una revisión para alterarla.
Map<String, Object?> _copy(Map<String, Object?> json) => {
  for (final entry in json.entries)
    entry.key: switch (entry.value) {
      final Map<String, Object?> map => {...map},
      final Object? other => other,
    },
};

/// Revisión abierta a la que se le aplica [change] sobre la `captura`.
Map<String, Object?> _withCapture(
  void Function(Map<String, Object?> capture) change, {
  Map<String, Object?>? base,
}) {
  final json = _copy(base ?? duplicateReviewJson());
  change(json['captura']! as Map<String, Object?>);
  return json;
}

/// Revisión abierta a la que se le aplica [change] sobre el `primer_envio`.
Map<String, Object?> _withFirst(
  void Function(Map<String, Object?> first) change,
) {
  final json = _copy(duplicateReviewJson());
  change(json['primer_envio']! as Map<String, Object?>);
  return json;
}

void main() {
  group('validateReason', () {
    test('9 caracteres es corto y 10 es suficiente', () {
      expect(validateReason('a' * 9), isNotNull);
      expect(validateReason('a' * 9), contains('al menos 10'));
      expect(validateReason('a' * 10), isNull);
    });

    test('1000 caracteres se admite y 1001 es demasiado', () {
      expect(validateReason('a' * 1000), isNull);
      expect(validateReason('a' * 1001), isNotNull);
      expect(validateReason('a' * 1001), contains('1000'));
    });

    test('cadena vacía es corta', () {
      expect(validateReason(''), isNotNull);
    });

    test('cuenta caracteres Unicode, no unidades UTF-16', () {
      // Cada borrego ocupa dos unidades UTF-16 y es un solo carácter.
      const sheep = '\u{1F411}';
      expect(sheep.length, 2);
      expect(validateReason(sheep * 9), isNotNull);
      expect(validateReason(sheep * 10), isNull);
      expect(validateReason(sheep * 1000), isNull);
      expect(validateReason(sheep * 1001), isNotNull);
      // Con letras acentuadas también son caracteres, no bytes.
      expect(validateReason('ñandúñandú'), isNull);
    });
  });

  group('DuplicateReview.tryParse válido', () {
    test('revisión abierta con primer envío BIRTH', () {
      final review = DuplicateReview.tryParse(duplicateReviewJson())!;
      expect(review.id, reviewIdOne);
      expect(review.version, 1);
      expect(review.status, DuplicateReviewStatus.underReview);
      expect(review.isOpen, isTrue);
      expect(review.basisCode, 'PREGNANCY');
      expect(review.captureStatusCode, 'UNDER_REVIEW');
      expect(review.reviewReasonCode, 'POSSIBLE_DUPLICATE');
      expect(review.needsInstitutionalReview, isFalse);
      expect(review.receiptStatus, CaptureReceiptStatus.underReview);
      expect(review.admittedBirthId, isNull);
      expect(review.admittedAwaitingEvidence, isFalse);
      expect(review.resolution, isNull);

      final capture = review.capture;
      expect(capture.id, reviewIdOne);
      expect(capture.version, 1);
      expect(capture.isBirth, isFalse);
      expect(capture.receivedAt, DateTime.utc(2026, 11, 18, 15));
      expect(capture.effectiveDate, const CalendarDate(2026, 11, 17));
      expect(capture.effectiveInstant, DateTime.utc(2026, 11, 17, 12, 30));
      expect(capture.actorId, captureActorId);
      expect(capture.offspring, hasLength(2));
      expect(capture.offspring.first.folio, 'CR-101');
      expect(capture.offspring.last.sexCode, 'MALE');
      expect(capture.offspring.first.breedCode, 'PRUEBA_PELIBUEY');
      expect(capture.offspring.first.colorCode, 'PRUEBA_BLANCO');
      expect(capture.evidenceCount, 0);

      final first = review.first;
      expect(first.id, firstBirthId);
      expect(first.version, 3);
      expect(first.isBirth, isTrue);
      expect(first.receivedAt, DateTime.utc(2026, 11, 17, 20));
      expect(first.effectiveInstant, isNull);
      expect(first.actorId, firstActorId);
      expect(first.offspring.map((item) => item.folio), ['CR-001', 'CR-002']);
    });

    test('las crías leídas no se pueden modificar', () {
      final review = duplicateReview();
      expect(
        () => review.capture.offspring.add(review.capture.offspring.first),
        throwsUnsupportedError,
      );
    });

    test('revisión enlazada como duplicado', () {
      final review = DuplicateReview.tryParse(linkedReviewJson())!;
      expect(review.status, DuplicateReviewStatus.linkedDuplicate);
      expect(review.isOpen, isFalse);
      expect(review.version, 2);
      expect(review.captureStatusCode, 'REJECTED');
      expect(review.receiptStatus, CaptureReceiptStatus.rejected);
      expect(review.resolution!.decision, DuplicateDecision.linkDuplicate);
      expect(review.resolution!.reason, validReason);
      expect(review.resolution!.resolvedAt, DateTime.utc(2026, 11, 19, 16));
      expect(review.admittedAwaitingEvidence, isFalse);
    });

    test('admitida con parto_id y acuse EVIDENCE_PENDING espera '
        'la fotografía', () {
      final review = DuplicateReview.tryParse(admittedReviewJson())!;
      expect(review.status, DuplicateReviewStatus.admittedDistinct);
      expect(review.admittedBirthId, admittedBirthId);
      expect(review.receiptStatus, CaptureReceiptStatus.evidencePending);
      expect(review.resolution!.decision, DuplicateDecision.admitDistinct);
      expect(review.admittedAwaitingEvidence, isTrue);
    });

    test('admitida con acuse CONFIRMED ya no espera fotografía', () {
      final review = DuplicateReview.tryParse(
        admittedReviewJson(evidencePending: false),
      )!;
      expect(review.admittedBirthId, admittedBirthId);
      expect(review.receiptStatus, CaptureReceiptStatus.confirmed);
      expect(review.admittedAwaitingEvidence, isFalse);
    });

    test('acuse EVIDENCE_PENDING sin parto admitido no espera fotografía', () {
      final review = DuplicateReview.tryParse(
        duplicateReviewJson(receiptStatus: 'EVIDENCE_PENDING'),
      )!;
      expect(review.admittedBirthId, isNull);
      expect(review.admittedAwaitingEvidence, isFalse);
    });

    test('primer envío de tipo REVIEW no es un parto guardado', () {
      final review = DuplicateReview.tryParse(
        duplicateReviewJson(firstKind: 'REVIEW'),
      )!;
      expect(review.first.isBirth, isFalse);
    });

    test('revisión institucional', () {
      final review = DuplicateReview.tryParse(
        duplicateReviewJson(
          institutional: true,
          reviewReason: 'INSTITUTIONAL_REVIEW',
        ),
      )!;
      expect(review.needsInstitutionalReview, isTrue);
      expect(review.reviewReasonCode, 'INSTITUTIONAL_REVIEW');
    });

    test('tolera campos nuevos y códigos desconocidos en lo que solo '
        'se muestra', () {
      final review = DuplicateReview.tryParse(
        duplicateReviewJson(
          basis: 'BASE_NUEVA_FICTICIA',
          reviewReason: 'MOTIVO_NUEVO_FICTICIO',
          captureStatus: 'ESTADO_NUEVO_FICTICIO',
          receiptStatus: 'ACUSE_NUEVO_FICTICIO',
          extra: {
            'campo_nuevo': {'anidado': true},
            'otro_campo': 7,
          },
        ),
      )!;
      expect(review.basisCode, 'BASE_NUEVA_FICTICIA');
      expect(review.reviewReasonCode, 'MOTIVO_NUEVO_FICTICIO');
      expect(review.captureStatusCode, 'ESTADO_NUEVO_FICTICIO');
      expect(review.receiptStatus, isNull);
    });

    test('tolera campos nuevos dentro de captura, primer envío y crías', () {
      final json = _withCapture((capture) => capture['campo_nuevo'] = 1);
      (json['primer_envio']! as Map<String, Object?>)['campo_nuevo'] = 'x';
      final crias = (json['captura']! as Map<String, Object?>)['crias']!;
      (crias as List<Object?>).add({
        ...offspringJson(folio: 'CR-103'),
        'campo_nuevo': [1, 2],
      });
      final review = DuplicateReview.tryParse(json)!;
      expect(review.capture.offspring, hasLength(3));
    });

    test('captura sin acuse ni coincidencia', () {
      final json = _withCapture((capture) => capture.remove('receipt'));
      json['coincidencia'] = null;
      final review = DuplicateReview.tryParse(json)!;
      expect(review.receiptStatus, isNull);
      expect(review.basisCode, isNull);
    });

    test('instante efectivo nulo se admite', () {
      final review = DuplicateReview.tryParse(
        duplicateReviewJson(captureInstant: null),
      )!;
      expect(review.capture.effectiveInstant, isNull);
    });

    test('cuenta crías vivas y nacidas muertas', () {
      final review = DuplicateReview.tryParse(
        duplicateReviewJson(
          captureOffspring: [
            offspringJson(folio: 'CR-201'),
            offspringJson(folio: 'CR-202', condition: 'STILLBORN'),
            offspringJson(folio: null, condition: 'STILLBORN'),
          ],
        ),
      )!;
      expect(review.capture.liveCount, 1);
      expect(review.capture.stillbornCount, 2);
      expect(review.capture.offspring.last.folio, isNull);
      expect(review.capture.offspring.last.stillborn, isTrue);
      expect(review.first.liveCount, 2);
      expect(review.first.stillbornCount, 0);
    });

    test('cuenta las fotografías declaradas', () {
      final json = _withCapture(
        (capture) => capture['evidence_ids'] = [fileIdOne, fileIdTwo],
      );
      expect(DuplicateReview.tryParse(json)!.capture.evidenceCount, 2);
    });

    test('peso como número y como texto', () {
      final review = DuplicateReview.tryParse(
        duplicateReviewJson(
          captureOffspring: [
            offspringJson(folio: 'CR-301', weight: 3.5),
            offspringJson(folio: 'CR-302', weight: 4),
            offspringJson(folio: 'CR-303', weight: '2.75'),
            offspringJson(folio: 'CR-304', weight: null),
            offspringJson(folio: 'CR-305', weight: ''),
          ],
        ),
      )!;
      expect(review.capture.offspring.map((item) => item.weightText), [
        '3.5',
        '4',
        '2.75',
        null,
        null,
      ]);
    });

    test('versión máxima de 32 bits se admite', () {
      expect(
        DuplicateReview.tryParse(duplicateReviewJson(version: 2147483647)),
        isNotNull,
      );
    });
  });

  group('DuplicateReview.tryParse rechaza', () {
    final cases = <String, Object? Function()>{
      'algo que no es objeto': () => [duplicateReviewJson()],
      'nulo': () => null,
      'id que no es UUID v4': () =>
          duplicateReviewJson(id: 'revision-ficticia-1'),
      'id UUID de otra versión': () =>
          duplicateReviewJson(id: '6f708192-0001-1f60-8b72-000000000101'),
      'versión 0': () => duplicateReviewJson(version: 0),
      'versión negativa': () => duplicateReviewJson(version: -1),
      'versión mayor que 2147483647': () =>
          duplicateReviewJson(version: 2147483648),
      'versión no entera': () => {...duplicateReviewJson(), 'version': 1.5},
      'versión como texto': () => {...duplicateReviewJson(), 'version': '1'},
      'estado desconocido': () => duplicateReviewJson(status: 'CERRADA'),
      'created_at mal formado': () =>
          duplicateReviewJson(createdAt: '2026-11-18 15:00'),
      'captura ausente': () => {...duplicateReviewJson()}..remove('captura'),
      'primer_envio ausente': () =>
          {...duplicateReviewJson()}..remove('primer_envio'),
      'captura que no es objeto': () => {
        ...duplicateReviewJson(),
        'captura': 'texto',
      },
      'crías de la captura que no son lista': () =>
          _withCapture((capture) => capture['crias'] = {'folio': 'CR-1'}),
      'crías del primer envío que no son lista': () =>
          _withFirst((first) => first['crias'] = null),
      'una cría que no es objeto': () =>
          _withCapture((capture) => capture['crias'] = ['CR-1']),
      'evidence_ids que no es lista': () =>
          _withCapture((capture) => capture['evidence_ids'] = null),
      'tipo de primer envío desconocido': () =>
          duplicateReviewJson(firstKind: 'ANIMAL'),
      'id del primer envío que no es UUID v4': () =>
          duplicateReviewJson(firstId: 'parto-ficticio-1'),
      'versión 0 del primer envío': () => duplicateReviewJson(firstVersion: 0),
      'created_at del primer envío mal formado': () =>
          duplicateReviewJson(firstCreatedAt: 'ayer'),
      'instante_efectivo mal formado': () =>
          duplicateReviewJson(captureInstant: '2026-11-17 12:30'),
      'instante_efectivo sin zona': () =>
          duplicateReviewJson(captureInstant: '2026-11-17T12:30:00'),
      'instante_efectivo del primer envío mal formado': () =>
          _withFirst((first) => first['instante_efectivo'] = 12),
      'acuse que no es objeto': () =>
          _withCapture((capture) => capture['receipt'] = 'CONFIRMED'),
      'abierta con resolución': () =>
          duplicateReviewJson(resolution: resolutionJson()),
      'enlazada sin resolución': () => duplicateReviewJson(
        status: 'LINKED_DUPLICATE',
        version: 2,
        captureStatus: 'REJECTED',
      ),
      'admitida sin resolución': () => duplicateReviewJson(
        status: 'ADMITTED_DISTINCT',
        version: 2,
        admittedBirth: admittedBirthId,
      ),
      'resolución que no es objeto': () => {
        ...linkedReviewJson(),
        'resolucion': 'LINK_DUPLICATE',
      },
      'resolución con decisión desconocida': () => duplicateReviewJson(
        status: 'LINKED_DUPLICATE',
        resolution: resolutionJson(decision: 'IGNORAR'),
      ),
      'resolución sin motivo': () => duplicateReviewJson(
        status: 'LINKED_DUPLICATE',
        resolution: {...resolutionJson()}..remove('motivo'),
      ),
      'resolución con instante mal formado': () => duplicateReviewJson(
        status: 'LINKED_DUPLICATE',
        resolution: resolutionJson(resolvedAt: '19/11/2026'),
      ),
      'parto_id que no es UUID': () => duplicateReviewJson(
        status: 'ADMITTED_DISTINCT',
        admittedBirth: 'parto-admitido-1',
        resolution: resolutionJson(decision: 'ADMIT_DISTINCT'),
      ),
    };
    for (final MapEntry(key: name, value: build) in cases.entries) {
      test(name, () => expect(DuplicateReview.tryParse(build()), isNull));
    }
  });

  group('EvidenceTarget', () {
    test('ficha: propósito ANIMAL, concesión de captura y etiqueta sin '
        'UUID', () {
      final animal = animalRecord(folio: 'OV-001');
      final target = EvidenceTarget.record(
        ranchId: 'rancho-ficticio-1',
        animal: animal,
      );
      expect(target.ranchId, 'rancho-ficticio-1');
      expect(target.resourceId, animalIdOne);
      expect(target.purpose, EvidencePurpose.animal);
      expect(target.permission, fichaEvidencePermission);
      expect(target.permission, 'animals.create');
      expect(target.label, 'la ficha del folio OV-001');
      expect(target.label, isNot(contains(animalIdOne)));
    });

    test('parto: propósito BIRTH, concesión de reproducción y etiqueta sin '
        'UUID', () {
      final target = EvidenceTarget.birth(
        ranchId: 'rancho-ficticio-1',
        birthId: admittedBirthId,
        label: 'el parto del 17/11/2026',
      );
      expect(target.resourceId, admittedBirthId);
      expect(target.purpose, EvidencePurpose.birth);
      expect(target.permission, birthEvidencePermission);
      expect(target.permission, 'reproduction.capture');
      expect(target.label, isNot(contains(admittedBirthId)));
    });

    test('ficha «Pendiente de evidencia»: trae la advertencia del parto', () {
      final target = EvidenceTarget.record(
        ranchId: 'rancho-ficticio-1',
        animal: animalRecord(folio: 'OV-002', quality: 'EVIDENCE_PENDING'),
      );
      expect(target.caveat, birthEvidenceCaveat);
      expect(target.caveat, contains('fotografía de ese parto'));
    });

    for (final quality in ['PROVISIONAL', 'COMPLETE']) {
      test('ficha $quality: sin advertencia', () {
        final target = EvidenceTarget.record(
          ranchId: 'rancho-ficticio-1',
          animal: animalRecord(folio: 'OV-003', quality: quality),
        );
        expect(target.caveat, isNull);
      });
    }

    test('parto: sin advertencia', () {
      final target = EvidenceTarget.birth(
        ranchId: 'rancho-ficticio-1',
        birthId: admittedBirthId,
        label: 'el parto del 17/11/2026',
      );
      expect(target.caveat, isNull);
    });
  });

  group('ServerFile.tryParse', () {
    test('Archivo disponible con tamaño', () {
      final file = ServerFile.tryParse({
        'id': fileIdOne,
        'status': 'AVAILABLE',
        'size_bytes': 2048,
        'campo_nuevo': true,
      })!;
      expect(file.id, fileIdOne);
      expect(file.statusCode, 'AVAILABLE');
      expect(file.sizeBytes, 2048);
      expect(file.isAvailable, isTrue);
    });

    test('Archivo en carga sin tamaño', () {
      final file = ServerFile.tryParse({
        'id': fileIdOne,
        'status': 'UPLOADING',
        'size_bytes': null,
      })!;
      expect(file.sizeBytes, isNull);
      expect(file.isAvailable, isFalse);
    });

    test('Archivo rechazado no está disponible', () {
      final file = ServerFile.tryParse({
        'id': fileIdOne,
        'status': 'REJECTED',
      })!;
      expect(file.isAvailable, isFalse);
    });

    final invalid = <String, Object?>{
      'no es objeto': 'archivo',
      'id que no es UUID v4': {'id': 'archivo-1', 'status': 'AVAILABLE'},
      'estado ausente': {'id': fileIdOne},
      'estado en minúsculas': {'id': fileIdOne, 'status': 'available'},
      'tamaño como texto': {
        'id': fileIdOne,
        'status': 'AVAILABLE',
        'size_bytes': '2048',
      },
      'tamaño decimal': {
        'id': fileIdOne,
        'status': 'AVAILABLE',
        'size_bytes': 20.5,
      },
    };
    for (final MapEntry(key: name, value: json) in invalid.entries) {
      test('rechaza: $name', () => expect(ServerFile.tryParse(json), isNull));
    }
  });

  group('fromCode de las enumeraciones', () {
    test('DuplicateReviewStatus', () {
      for (final value in DuplicateReviewStatus.values) {
        expect(DuplicateReviewStatus.fromCode(value.code), value);
      }
      expect(
        DuplicateReviewStatus.fromCode('UNDER_REVIEW'),
        DuplicateReviewStatus.underReview,
      );
      expect(DuplicateReviewStatus.fromCode('under_review'), isNull);
      expect(DuplicateReviewStatus.fromCode(null), isNull);
      expect(DuplicateReviewStatus.fromCode(1), isNull);
    });

    test('DuplicateDecision', () {
      expect(
        DuplicateDecision.fromCode('LINK_DUPLICATE'),
        DuplicateDecision.linkDuplicate,
      );
      expect(
        DuplicateDecision.fromCode('ADMIT_DISTINCT'),
        DuplicateDecision.admitDistinct,
      );
      expect(DuplicateDecision.fromCode('IGNORAR'), isNull);
      expect(DuplicateDecision.fromCode(null), isNull);
    });

    test('CaptureReceiptStatus', () {
      for (final value in CaptureReceiptStatus.values) {
        expect(CaptureReceiptStatus.fromCode(value.code), value);
      }
      expect(
        CaptureReceiptStatus.fromCode('EVIDENCE_PENDING'),
        CaptureReceiptStatus.evidencePending,
      );
      expect(CaptureReceiptStatus.fromCode('OTRO'), isNull);
    });

    test('EvidencePurpose', () {
      expect(EvidencePurpose.fromCode('BIRTH'), EvidencePurpose.birth);
      expect(EvidencePurpose.fromCode('ANIMAL'), EvidencePurpose.animal);
      expect(EvidencePurpose.fromCode('animal'), isNull);
      expect(EvidencePurpose.fromCode(null), isNull);
    });
  });
}
