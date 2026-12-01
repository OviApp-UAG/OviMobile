// Tipos del puerto de «Pendientes del rancho» (MOB-018): escrituras con
// `operation_id`, su forma guardada, sus cuerpos, sus destinos y la
// traducción de un VALIDATION_ERROR. Todos los datos son ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_models.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';

import '../../support/fixtures.dart';
import '../../support/pending_review_fakes.dart';

void main() {
  group('DuplicateResolution', () {
    test('cuerpo exacto de la solicitud', () {
      final write = testResolution(decision: DuplicateDecision.admitDistinct);
      expect(write.toBody(), {
        'operation_id': operationIdOne,
        'base_version': 1,
        'decision': 'ADMIT_DISTINCT',
        'first_resource_version': 3,
        'motivo': validReason,
      });
    });

    test('ida y vuelta por JSON', () {
      final write = testResolution();
      final json = write.toJson();
      expect(json['kind'], DuplicateResolution.kind);
      expect(json['ranch_id'], ranchOne.id);
      final read = ReviewWrite.fromJson(json);
      expect(read, isA<DuplicateResolution>());
      read as DuplicateResolution;
      expect(read.operationId, write.operationId);
      expect(read.ranchId, write.ranchId);
      expect(read.label, write.label);
      expect(read.reviewId, write.reviewId);
      expect(read.baseVersion, write.baseVersion);
      expect(read.firstResourceVersion, write.firstResourceVersion);
      expect(read.decision, write.decision);
      expect(read.reason, write.reason);
      expect(read.toJson(), json);
    });

    test('no se conserva si el servidor no la procesó', () {
      expect(testResolution().keptWhenNotProcessed, isFalse);
    });

    test('destino igual al de duplicateTargetKey, sin distinguir '
        'mayúsculas del id', () {
      final write = testResolution(reviewId: reviewIdOne.toUpperCase());
      expect(write.targetKey, duplicateTargetKey(ranchOne.id, reviewIdOne));
      expect(
        write.targetKey,
        isNot(duplicateTargetKey(ranchOne.id, reviewIdTwo)),
      );
      expect(
        write.targetKey,
        isNot(duplicateTargetKey(ranchTwo.id, reviewIdOne)),
      );
    });
  });

  group('EvidenceUpload', () {
    test('campos de texto del multipart', () {
      final write = testUpload(purpose: EvidencePurpose.birth);
      expect(write.toFields(), {
        'file_id': fileIdOne,
        'operation_id': operationIdTwo,
        'resource_id': firstBirthId,
        'purpose': 'BIRTH',
        'sha256': testImage().hash,
      });
    });

    test('ida y vuelta por JSON', () {
      final write = testUpload();
      final json = write.toJson();
      expect(json['kind'], EvidenceUpload.kind);
      final read = ReviewWrite.fromJson(json);
      expect(read, isA<EvidenceUpload>());
      read as EvidenceUpload;
      expect(read.operationId, write.operationId);
      expect(read.ranchId, write.ranchId);
      expect(read.label, write.label);
      expect(read.fileId, write.fileId);
      expect(read.resourceId, write.resourceId);
      expect(read.purpose, write.purpose);
      expect(read.sha256, write.sha256);
      expect(read.toJson(), json);
    });

    test('se conserva si el servidor no la procesó', () {
      expect(testUpload().keptWhenNotProcessed, isTrue);
    });

    test('destino igual al de evidenceTargetKey del mismo registro', () {
      final write = testUpload(
        resourceId: firstBirthId.toUpperCase(),
        purpose: EvidencePurpose.birth,
      );
      final target = EvidenceTarget.birth(
        ranchId: ranchOne.id,
        birthId: firstBirthId,
        label: 'el parto del 17/11/2026',
      );
      expect(write.targetKey, evidenceTargetKey(target));
      // Otro propósito sobre el mismo recurso es otro destino.
      expect(
        testUpload(purpose: EvidencePurpose.animal).targetKey,
        isNot(evidenceTargetKey(target)),
      );
      // Una resolución nunca comparte destino con una carga.
      expect(
        write.targetKey,
        isNot(duplicateTargetKey(ranchOne.id, firstBirthId)),
      );
    });
  });

  group('ReviewWrite.fromJson rechaza JSON corrupto', () {
    Map<String, Object?> resolution(Map<String, Object?> changes) => {
      ...testResolution().toJson(),
      ...changes,
    };
    Map<String, Object?> upload(Map<String, Object?> changes) => {
      ...testUpload().toJson(),
      ...changes,
    };

    final cases = <String, Object? Function()>{
      'no es objeto': () => 'duplicate_resolution',
      'kind desconocido': () => resolution({'kind': 'otra_cosa'}),
      'kind ausente': () => {...testResolution().toJson()}..remove('kind'),
      'operation_id inválido': () =>
          resolution({'operation_id': 'operacion-ficticia-1'}),
      'operation_id UUID de otra versión': () =>
          resolution({'operation_id': 'a3b4c5d6-0001-13a4-8fb6-000000000501'}),
      'ranch_id vacío': () => resolution({'ranch_id': ''}),
      'etiqueta vacía': () => resolution({'label': ''}),
      'review_id que no es UUID': () => resolution({'review_id': 'revision-1'}),
      'base_version 0': () => resolution({'base_version': 0}),
      'base_version como texto': () => resolution({'base_version': '1'}),
      'first_resource_version 0': () =>
          resolution({'first_resource_version': 0}),
      'decisión desconocida': () => resolution({'decision': 'IGNORAR'}),
      'motivo corto': () => resolution({'motivo': 'Muy corto'}),
      'motivo demasiado largo': () => resolution({'motivo': 'a' * 1001}),
      'motivo ausente': () => {...testResolution().toJson()}..remove('motivo'),
      'file_id inválido': () => upload({'file_id': 'archivo-1'}),
      'resource_id que no es UUID': () => upload({'resource_id': 'ficha-1'}),
      'propósito desconocido': () => upload({'purpose': 'OTRO'}),
      'sha256 corto': () => upload({'sha256': 'abc123'}),
      'sha256 en mayúsculas': () =>
          upload({'sha256': testImage().hash.toUpperCase()}),
      'sha256 con caracteres no hexadecimales': () =>
          upload({'sha256': 'g' * 64}),
    };
    for (final MapEntry(key: name, value: build) in cases.entries) {
      test(name, () => expect(ReviewWrite.fromJson(build()), isNull));
    }
  });

  group('reviewRejectedFrom', () {
    test('separa incidencias por campo y generales; conserva la primera '
        'de cada campo', () {
      final rejected = reviewRejectedFrom(
        details: const [
          ApiErrorDetail(field: 'motivo', code: 'TOO_SHORT', message: 'Corto.'),
          ApiErrorDetail(field: 'motivo', code: 'OTRO', message: 'Segundo.'),
          ApiErrorDetail(field: 'decision', code: 'INVALID', message: 'Mal.'),
          ApiErrorDetail(field: null, code: 'GENERAL', message: 'General.'),
        ],
        supportReference: 'req-prueba-pendientes',
      );
      expect(rejected.fieldErrors, {'motivo': 'Corto.', 'decision': 'Mal.'});
      expect(rejected.general, ['General.']);
      expect(rejected.supportReference, 'req-prueba-pendientes');
      expect(() => rejected.fieldErrors['x'] = 'y', throwsUnsupportedError);
      expect(() => rejected.general.add('y'), throwsUnsupportedError);
    });

    test('sin incidencias', () {
      final rejected = reviewRejectedFrom(details: const []);
      expect(rejected.fieldErrors, isEmpty);
      expect(rejected.general, isEmpty);
      expect(rejected.supportReference, isNull);
    });
  });

  group('RanchAffiliationLoaded.institutional', () {
    test('activa o con salida pendiente es institucional', () {
      expect(
        const RanchAffiliationLoaded(statusCode: 'ACTIVE').institutional,
        isTrue,
      );
      expect(
        const RanchAffiliationLoaded(statusCode: 'WITHDRAWAL_PENDING')
            .institutional,
        isTrue,
      );
    });

    test('independiente, terminada o pendiente no es institucional', () {
      for (final code in [null, 'ENDED', 'PENDING', 'OTRO']) {
        expect(
          RanchAffiliationLoaded(statusCode: code).institutional,
          isFalse,
          reason: '$code',
        );
      }
    });
  });
}
