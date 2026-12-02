import 'dart:convert';

import '../../api/contract_reader.dart';
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';

const birthCorrectionKind = 'BIRTH_CORRECTION';

/// Identifies the authorized session, including renewed sessions for one user.
typedef CorrectionIdentity = ({
  String accountId,
  String ranchId,
  String? affiliationId,
  Object session,
  int generation,
});

enum CorrectionStatus {
  pending('PENDING', 'Pendiente'),
  approved('APPROVED', 'Aprobada'),
  rejected('REJECTED', 'Rechazada'),
  cancelled('CANCELLED', 'Cancelada');

  const CorrectionStatus(this.code, this.label);
  final String code;
  final String label;
}

const correctionFields = {
  'fecha_efectiva': 'Fecha efectiva',
  'hora_efectiva': 'Hora efectiva',
  'gestacion_id': 'Gestación',
  'crias': 'Datos de crías',
  'anular_crias': 'Crías propuestas para anulación',
  'evidence_replace': 'Sustitución de evidencia',
};

bool validCorrectionReason(String value) =>
    value.trim().runes.length >= 10 && value.trim().runes.length <= 1000;

bool positiveVersion(Object? value) => value is int && value > 0;

bool correctionId(Object? value) => value is String && isOperationId(value);

bool validCorrectionDate(String value) {
  final parsed = DateTime.tryParse(value);
  return parsed != null &&
      parsed.toIso8601String().split('T').first == value &&
      value.length == 10 &&
      parsed.year > 0;
}

final class BirthChange {
  BirthChange(this.field, Object? value) : _value = jsonEncode(value);
  final String field;
  final String _value;

  Object? get value => jsonDecode(_value);
  Map<String, Object?> toJson() => {'field': field, 'value': value};
}

bool validBirthChanges(
  List<BirthChange> changes,
  Map<String, int>? offspring, {
  Set<String>? linkedEvidence,
}) {
  if (changes.isEmpty ||
      changes.length > correctionFields.length ||
      changes.map((change) => change.field).toSet().length != changes.length) {
    return false;
  }
  final usedChildren = <String>{};
  for (final change in changes) {
    final value = change.value;
    final valid = switch (change.field) {
      'fecha_efectiva' => value is String && validCorrectionDate(value),
      'hora_efectiva' =>
        value == null ||
            value is String &&
                RegExp(
                  r'^(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
                ).hasMatch(value) &&
                value.length <= 32,
      'gestacion_id' => value == null || correctionId(value),
      'crias' || 'anular_crias' =>
        value is List<Object?> &&
            value.isNotEmpty &&
            value.length <= 1000 &&
            value.every((child) {
              if (child is! Map<String, Object?>) return false;
              final id = child['animal_id'];
              final version = child['base_version'];
              if (id is! String ||
                  !correctionId(id) ||
                  !positiveVersion(version) ||
                  (offspring != null && offspring[id] != version) ||
                  !usedChildren.add(id)) {
                return false;
              }
              if (change.field == 'anular_crias') return child.length == 2;
              return child.length > 2 &&
                  child.entries.every((entry) {
                    final value = entry.value;
                    return switch (entry.key) {
                      'animal_id' || 'base_version' => true,
                      'sexo' => const {
                        'FEMALE',
                        'MALE',
                        'UNDETERMINED',
                      }.contains(value),
                      'condicion_nacimiento' => const {
                        'LIVE',
                        'STILLBORN',
                      }.contains(value),
                      'raza_codigo' || 'color_codigo' =>
                        value is String &&
                            value.trim().isNotEmpty &&
                            value.runes.length <= 40,
                      'peso_nacimiento_kg' =>
                        value is num &&
                            value >= 0.01 &&
                            value < 10000 &&
                            RegExp(r'^\d+(?:\.\d{1,2})?$')
                                .hasMatch(value.toString()),
                      'padre' => _validParent(value),
                      _ => false,
                    };
                  });
            }),
      'evidence_replace' =>
        value is Map<String, Object?> &&
            value.length == 2 &&
            correctionId(value['old_file_id']) &&
            correctionId(value['new_file_id']) &&
            value['old_file_id'] != value['new_file_id'] &&
            (linkedEvidence == null ||
                linkedEvidence.contains(value['old_file_id']) &&
                    linkedEvidence.contains(value['new_file_id'])),
      _ => false,
    };
    if (!valid) return false;
  }
  return true;
}

bool _validParent(Object? value) {
  if (value is! Map<String, Object?> ||
      ParentReference.tryParse(value) == null ||
      !value.keys.every(
        const {
          'tipo',
          'certeza',
          'animal_id',
          'referencia_externa_id',
          'motivo',
          'evidence_ids',
        }.contains,
      )) {
    return false;
  }
  final reason = value['motivo'];
  final evidence = value['evidence_ids'];
  return (!value.containsKey('motivo') ||
          reason is String && reason.trim().runes.length <= 1000) &&
      (!value.containsKey('evidence_ids') ||
          evidence is List<Object?> &&
              evidence.length <= 20 &&
              evidence.every(correctionId));
}

/// Snapshot supplied by a host that has authorized an actual birth read.
final class AuthorizedBirth {
  AuthorizedBirth({
    required this.identity,
    required this.birthId,
    required this.version,
    Map<String, int> offspringVersions = const {},
    Iterable<String> evidenceIds = const [],
  }) : offspringVersions = Map.unmodifiable(offspringVersions),
       evidenceIds = Set.unmodifiable(evidenceIds);

  final CorrectionIdentity identity;
  final String birthId;
  final int version;
  final Map<String, int> offspringVersions;
  final Set<String> evidenceIds;
}

final class CorrectionRequest {
  const CorrectionRequest._({
    required this.id,
    required this.ranchId,
    required this.birthId,
    required this.requestVersion,
    required this.targetBirthVersion,
    required this.currentBirthVersion,
    required this.status,
    required this.requesterId,
    required this.changes,
    required this.reason,
    required this.evidenceIds,
    required this.noEvidenceReason,
  });

  final String id;
  final String ranchId;
  final String birthId;
  final int requestVersion;
  final int targetBirthVersion;
  final int currentBirthVersion;
  final CorrectionStatus status;
  final String requesterId;
  final List<BirthChange> changes;
  final String reason;
  final List<String> evidenceIds;
  final String? noEvidenceReason;

  bool canCancel(String accountId) =>
      status == CorrectionStatus.pending && requesterId == accountId;

  static CorrectionRequest? tryParse(Object? json, String ranchId) {
    if (json is! Map<String, Object?> ||
        json['kind'] != birthCorrectionKind ||
        json['ranch_id'] != ranchId) {
      return null;
    }
    final id = json['id'];
    final birth = json['resource_id'];
    final version = json['version'];
    final target = json['resource_version'];
    final current = json['current_resource_version'];
    final requester = json['requested_by'];
    final status = CorrectionStatus.values
        .where((status) => status.code == json['status'])
        .firstOrNull;
    final reason = json['motivo'];
    final justification = json['sin_evidencia_motivo'];
    final evidence = json['evidence_ids'];
    final proposed = json['proposed_changes'];
    if (!correctionId(id) ||
        !correctionId(birth) ||
        !positiveVersion(version) ||
        !positiveVersion(target) ||
        !positiveVersion(current) ||
        status == null ||
        requester is! Map<String, Object?> ||
        !correctionId(requester['id']) ||
        reason is! String ||
        !validCorrectionReason(reason) ||
        evidence is! List<Object?> ||
        evidence.length > 20 ||
        evidence.toSet().length != evidence.length ||
        !evidence.every(correctionId) ||
        (justification != null &&
            (justification is! String ||
                !validCorrectionReason(justification))) ||
        (evidence.isEmpty &&
            (justification is! String ||
                !validCorrectionReason(justification))) ||
        proposed is! List<Object?> ||
        proposed.isEmpty ||
        proposed.length > correctionFields.length) {
      return null;
    }
    final changes = <BirthChange>[];
    for (final item in proposed) {
      if (item is! Map<String, Object?> ||
          item.length != 2 ||
          !correctionFields.containsKey(item['field']) ||
          !item.containsKey('value')) {
        return null;
      }
      changes.add(BirthChange(item['field']! as String, item['value']));
    }
    if (!validBirthChanges(changes, null)) return null;
    return CorrectionRequest._(
      id: id! as String,
      ranchId: ranchId,
      birthId: birth! as String,
      requestVersion: version! as int,
      targetBirthVersion: target! as int,
      currentBirthVersion: current! as int,
      status: status,
      requesterId: requester['id']! as String,
      changes: List.unmodifiable(changes),
      reason: reason,
      evidenceIds: List.unmodifiable(evidence.cast<String>()),
      noEvidenceReason: justification as String?,
    );
  }
}

typedef CorrectionPage = ({
  List<CorrectionRequest> requests,
  AnimalPagination pagination,
});
