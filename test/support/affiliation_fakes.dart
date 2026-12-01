// Doble programable de AffiliationService y datos de afiliación, exclusivos
// de las pruebas. Todos los datos son ficticios.

import 'dart:async';

import 'package:ovimobile/affiliations/affiliation_models.dart';
import 'package:ovimobile/affiliations/affiliation_service.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';

/// Versión ficticia de las condiciones de afiliación.
const String testTermsVersion = 'prueba-1';

const String associationOneId = '0a000000-0000-4000-8000-000000000001';
const String associationTwoId = '0a000000-0000-4000-8000-000000000002';
const String affiliationOneId = '0f000000-0000-4000-8000-000000000001';
const String affiliationTwoId = '0f000000-0000-4000-8000-000000000002';

const AssociationSummary associationOne = AssociationSummary(
  id: associationOneId,
  name: 'Asociación Ficticia Uno',
);
const AssociationSummary associationTwo = AssociationSummary(
  id: associationTwoId,
  name: 'Asociación Ficticia Dos',
);

/// Códigos del expediente institucional, como los entrega el servidor.
const List<String> institutionalCodes = [
  'IDENTIFICATION',
  'INVENTORY',
  'BIRTHS',
  'FILIATION',
  'PROCEDURES',
];

/// Afiliación ficticia. Las fechas por omisión son de noviembre de 2026.
AffiliationRecord affiliationRecord({
  String id = affiliationOneId,
  int version = 1,
  String associationId = associationOneId,
  AffiliationStatus status = AffiliationStatus.active,
  String? statusCode,
  List<String> sharedSections = institutionalCodes,
  DateTime? requestedAt,
  DateTime? activeFrom,
  DateTime? withdrawalRequestedAt,
  DateTime? withdrawalDueAt,
  DateTime? endedAt,
}) => AffiliationRecord(
  id: id,
  version: version,
  associationId: associationId,
  status: status,
  statusCode: statusCode ?? status.code ?? 'CODIGO_FUTURO',
  sharedSections: sharedSections,
  termsVersion: testTermsVersion,
  requestedAt: requestedAt ?? DateTime.utc(2026, 11, 2, 16),
  activeFrom: activeFrom,
  withdrawalRequestedAt: withdrawalRequestedAt,
  withdrawalDueAt: withdrawalDueAt,
  endedAt: endedAt,
);

/// Llamada registrada a [FakeAffiliationService.send].
typedef AffiliationCall = ({
  String ranchId,
  AffiliationWriteDraft draft,
  String operationId,
});

/// Servicio falso: registra cada llamada y responde con lo programado.
final class FakeAffiliationService implements AffiliationService {
  /// Historial que devuelve `listAffiliations`, por rancho. Un rancho sin
  /// entrada no tiene afiliaciones.
  final Map<String, List<AffiliationRecord>> affiliations = {};

  /// Si no es `null`, `listAffiliations` falla con esto.
  AffiliationListFailed? listFailure;

  /// Directorio que devuelve `listAssociations`.
  List<AssociationSummary> directory = [associationOne, associationTwo];

  /// Si no es `null`, `listAssociations` falla con esto.
  AssociationListFailed? directoryFailure;

  /// Ranchos cuyo historial se consultó, en orden.
  final List<String> listCalls = [];

  /// Filtros de nombre con que se consultó el directorio, en orden.
  final List<String?> directoryCalls = [];

  /// Envíos recibidos, en orden.
  final List<AffiliationCall> calls = [];

  /// Respuestas de `send`, en orden; si se agotan, registra la escritura
  /// (ver [applyOnSuccess]).
  final List<AffiliationWriteResult> results = [];

  /// Si no es `null`, el siguiente envío espera a que se complete.
  Completer<AffiliationWriteResult>? pendingSend;

  /// Identificadores cuyo acuse se consultó, en orden.
  final List<String> lookups = [];

  /// Respuestas de la consulta del acuse, en orden; si se agotan, el
  /// servidor no conoce la operación (404).
  final List<ReceiptLookupResult> receipts = [];

  /// Si no es `null`, la siguiente consulta del acuse espera.
  Completer<ReceiptLookupResult>? pendingLookup;

  /// La consulta del acuse lanza, como no debería hacerlo.
  bool lookupThrows = false;

  /// Llamadas en el orden en que ocurrieron: `lookup` o `send`.
  final List<String> order = [];

  /// Con respuestas agotadas, un envío exitoso también cambia el historial,
  /// como lo haría el servidor.
  bool applyOnSuccess = true;

  /// Instante que el servidor ficticio usa como «ahora».
  DateTime serverNow = DateTime.utc(2026, 11, 27, 18);

  @override
  Future<AffiliationListResult> listAffiliations(
    String ranchId, {
    int page = 1,
    int pageSize = 25,
  }) async {
    listCalls.add(ranchId);
    final failure = listFailure;
    if (failure != null) {
      return failure;
    }
    final all = affiliations[ranchId] ?? const <AffiliationRecord>[];
    final start = (page - 1) * pageSize;
    final items = all.skip(start).take(pageSize).toList();
    return AffiliationListLoaded(
      affiliations: items,
      page: page,
      hasNext: start + items.length < all.length,
    );
  }

  @override
  Future<AssociationListResult> listAssociations({
    String? name,
    int page = 1,
    int pageSize = 25,
  }) async {
    directoryCalls.add(name);
    final failure = directoryFailure;
    if (failure != null) {
      return failure;
    }
    final matching = [
      for (final association in directory)
        if (name == null ||
            association.name.toLowerCase().contains(name.toLowerCase()))
          association,
    ];
    final start = (page - 1) * pageSize;
    final items = matching.skip(start).take(pageSize).toList();
    return AssociationListLoaded(
      associations: items,
      page: page,
      hasNext: start + items.length < matching.length,
    );
  }

  @override
  Future<AffiliationWriteResult> send(
    String ranchId,
    AffiliationWriteDraft draft, {
    required String operationId,
  }) async {
    calls.add((ranchId: ranchId, draft: draft, operationId: operationId));
    order.add('send');
    final waiting = pendingSend;
    if (waiting != null) {
      pendingSend = null;
      return waiting.future;
    }
    if (results.isNotEmpty) {
      return results.removeAt(0);
    }
    return applyOnSuccess ? apply(ranchId, draft) : doneFor(draft);
  }

  @override
  Future<ReceiptLookupResult> lookupOperation(String operationId) async {
    lookups.add(operationId);
    order.add('lookup');
    if (lookupThrows) throw Exception('fallo ficticio');
    final waiting = pendingLookup;
    if (waiting != null) {
      pendingLookup = null;
      return waiting.future;
    }
    return receipts.isNotEmpty ? receipts.removeAt(0) : const ReceiptAbsent();
  }

  /// Registra [draft] en el historial ficticio, como lo haría el servidor, y
  /// devuelve su resultado.
  AffiliationWriteDone apply(String ranchId, AffiliationWriteDraft draft) {
    final list = affiliations.putIfAbsent(ranchId, () => []);
    switch (draft) {
      case AffiliationRequestDraft():
        list.insert(
          0,
          affiliationRecord(
            id: affiliationTwoId,
            associationId: draft.associationId,
            status: AffiliationStatus.pending,
            sharedSections: [for (final s in draft.sharedSections) s.code],
            requestedAt: serverNow,
          ),
        );
      case WithdrawalDraft():
        final index = list.indexWhere((a) => a.id == draft.affiliationId);
        if (index >= 0) {
          final current = list[index];
          list[index] = affiliationRecord(
            id: current.id,
            version: current.version + 1,
            associationId: current.associationId,
            status: AffiliationStatus.withdrawalPending,
            sharedSections: [
              for (final code in current.sharedSections)
                if (!(SharedSection.fromCode(code)?.optional ?? false)) code,
            ],
            requestedAt: current.requestedAt,
            activeFrom: current.activeFrom,
            withdrawalRequestedAt: serverNow,
            // Viernes 27 de noviembre de 2026: vence el sábado 5 de
            // diciembre a las 00:00 del centro de México (06:00 UTC).
            withdrawalDueAt: DateTime.utc(2026, 12, 5, 6),
          );
        }
    }
    return doneFor(draft);
  }

  /// Resultado exitoso que corresponde a [draft].
  static AffiliationWriteDone doneFor(AffiliationWriteDraft draft) =>
      AffiliationWriteDone(
        outcome: switch (draft) {
          AffiliationRequestDraft() =>
            AffiliationWriteOutcome.requestRegistered,
          WithdrawalDraft() => AffiliationWriteOutcome.withdrawalRegistered,
        },
      );
}

/// Envío con resultado desconocido (tiempo agotado).
const AffiliationWriteFailed unknownAffiliationOutcome = AffiliationWriteFailed(
  message: UserMessage(
    title: 'El servidor de OviApp tardó demasiado en responder.',
    action: 'Intenta de nuevo en unos minutos.',
  ),
  kind: AffiliationFailureKind.outcomeUnknown,
);

/// Borrador ficticio de solicitud de afiliación.
AffiliationRequestDraft requestDraft({
  AssociationSummary association = associationOne,
  Iterable<SharedSection> optionalSections = const [],
}) => AffiliationRequestDraft(
  associationId: association.id,
  associationName: association.name,
  optionalSections: optionalSections,
  termsVersion: testTermsVersion,
);

/// Borrador ficticio de solicitud de baja.
WithdrawalDraft withdrawalDraft({
  String affiliationId = affiliationOneId,
  int baseVersion = 2,
  String reason = 'Motivo ficticio de la baja del rancho.',
}) => WithdrawalDraft(
  affiliationId: affiliationId,
  baseVersion: baseVersion,
  reason: reason,
  associationName: associationOne.name,
);
