import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'finance_models.dart';
import 'finance_service.dart';

/// API-049 adapter. All paths are rooted in the requested ranch scope.
final class ApiFinanceService implements FinanceService {
  ApiFinanceService(this._client, {OperationReceiptLookup? receipts})
    : _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;
  final OperationReceiptLookup _receipts;

  String _entries(String ranchId) => 'ranches/$ranchId/financial-entries/';
  String _periods(String ranchId) => 'ranches/$ranchId/financial-periods/';

  @override
  Future<FinanceResult> listEntries({required String ranchId}) async {
    final result = await _client.get(_entries(ranchId));
    if (result is ApiSuccess) {
      final raw = result.data;
      final list = raw is List<Object?>
          ? raw
          : raw is Map<String, Object?> && raw['results'] is List<Object?>
          ? raw['results'] as List<Object?>
          : null;
      if (list == null) {
        return FinanceFailed(
          message: const UserMessage(
            title: 'No se pudo leer la información financiera.',
            action: 'Intenta de nuevo.',
          ),
          supportReference: result.requestId,
        );
      }
      final entries = <FinanceEntry>[];
      for (final item in list) {
        final entry = FinanceEntry.tryParse(item, ranchId: ranchId);
        if (entry == null) {
          return FinanceFailed(
            message: const UserMessage(
              title: 'El servidor respondió con información financiera incompleta.',
              action: 'Intenta de nuevo más tarde.',
            ),
            supportReference: result.requestId,
          );
        }
        entries.add(entry);
      }
      return FinanceLoaded(entries);
    }
    return _failed(result);
  }

  @override
  Future<FinanceResult> cashReport({
    required String ranchId,
    required String from,
    required String to,
  }) async {
    final result = await _client.get(
      'ranches/$ranchId/reports/cash/?fecha_desde=$from&fecha_hasta=$to',
    );
    if (result is ApiSuccess) {
      final report = FinanceCashReport.tryParse(result.data);
      if (report != null) return FinanceCashLoaded(report);
      return FinanceFailed(
        message: const UserMessage(
          title: 'No se pudo leer el informe de caja.',
          action: 'Revisa el periodo y vuelve a intentarlo.',
        ),
        supportReference: result.requestId,
      );
    }
    return _failed(result);
  }

  @override
  Future<List<FinancePeriod>> periods({required String ranchId}) async {
    final result = await _client.get(_periods(ranchId));
    if (result is! ApiSuccess) return const [];
    final raw = result.data;
    final values = raw is List<Object?>
        ? raw
        : raw is Map<String, Object?> && raw['results'] is List<Object?>
        ? raw['results'] as List<Object?>
        : const <Object?>[];
    return values
        .map(FinancePeriod.tryParse)
        .whereType<FinancePeriod>()
        .toList();
  }

  @override
  Future<FinanceOperationResult> feedBudget({
    required String ranchId,
    required FeedBudgetQuery query,
  }) async {
    final ids = query.animalIds.map(Uri.encodeComponent).join(',');
    final result = await _client.get(
      'ranches/$ranchId/reports/feed-budget/?formula_id=${Uri.encodeComponent(query.formulaId)}&formula_version=${query.formulaVersion}&animal_ids=$ids&fecha_desde=${_date(query.from)}&fecha_hasta=${_date(query.to)}',
    );
    if (result is ApiSuccess) {
      return FinanceOperationResult(succeeded: true, data: result.data);
    }
    return FinanceOperationResult(
      succeeded: false,
      message: _failed(result).message.title,
    );
  }

  @override
  Future<FinanceOperationResult> preparePeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  }) => _periodAction(
    ranchId,
    period,
    'prepare',
    reason,
    operationId,
    includeVersion: false,
  );

  @override
  Future<FinanceOperationResult> closePeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  }) => _periodAction(
    ranchId,
    period,
    'close',
    reason,
    operationId,
    includeVersion: true,
  );

  @override
  Future<FinanceOperationResult> reopenPeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  }) => _periodAction(
    ranchId,
    period,
    'reopen',
    reason,
    operationId,
    includeVersion: true,
  );

  Future<FinanceOperationResult> _periodAction(
    String ranchId,
    FinancePeriod period,
    String action,
    String reason,
    String operationId, {
    required bool includeVersion,
  }) async {
    final result = await _client.post(
      '${_periods(ranchId)}${period.id}/$action/',
      body: {
        'operation_id': operationId,
        if (includeVersion) 'base_version': period.version,
        'motivo': reason.trim(),
      },
    );
    return result is ApiSuccess
        ? FinanceOperationResult(succeeded: true, data: result.data)
        : FinanceOperationResult(
            succeeded: false,
            message: _failed(result).message.title,
          );
  }

  @override
  Future<FinanceOperationResult> compensatingAdjustment({
    required String ranchId,
    required FinancePeriod period,
    required String entryId,
    required FinanceEntryDraft draft,
    required String reason,
    required String operationId,
  }) async {
    final validation = draft.validate();
    if (validation != null) {
      return FinanceOperationResult(succeeded: false, message: validation);
    }
    final result = await _client.post(
      '${_entries(ranchId)}$entryId/adjustments/',
      body: {
        'operation_id': operationId,
        'financial_period_id': period.id,
        'motivo': reason.trim(),
        'fecha_hecho': _date(draft.eventDate),
        'tipo': draft.type == FinanceType.income ? 'INCOME' : 'EXPENSE',
        'categoria_codigo': draft.category.code,
        'descripcion': draft.description.trim(),
        'importe_mxn': draft.amountMxn,
        'estado_pago': draft.status == FinancePaymentState.paid
            ? 'PAID'
            : 'PENDING',
        if (draft.paymentDate != null) 'fecha_pago': _date(draft.paymentDate!),
      },
    );
    return result is ApiSuccess
        ? FinanceOperationResult(succeeded: true, data: result.data)
        : FinanceOperationResult(
            succeeded: false,
            message: _failed(result).message.title,
          );
  }

  @override
  Future<FinanceSaveResult> createEntry({
    required String ranchId,
    required FinanceEntryDraft draft,
    required String operationId,
  }) async {
    final validation = draft.validate();
    if (validation != null) {
      return FinanceSaveFailed(
        FinanceFailed(
          message: UserMessage(
            title: validation,
            action: 'Revisa los datos e intenta de nuevo.',
          ),
        ),
      );
    }
    final body = <String, Object?>{
      'operation_id': operationId,
      'fecha_hecho': _date(draft.eventDate),
      'tipo': draft.type == FinanceType.income ? 'INCOME' : 'EXPENSE',
      'categoria_codigo': draft.category.code,
      'descripcion': draft.description.trim(),
      'importe_mxn': draft.amountMxn,
      'estado_pago': draft.status == FinancePaymentState.paid
          ? 'PAID'
          : 'PENDING',
      if (draft.status == FinancePaymentState.paid)
        'fecha_pago': _date(draft.paymentDate!),
      if (draft.reference?.trim().isNotEmpty == true)
        'contraparte': draft.reference!.trim(),
      if (draft.receiptId?.trim().isNotEmpty == true)
        'comprobante_id': draft.receiptId!.trim(),
      if (draft.originSaleId != null) 'movement_id': draft.originSaleId,
    };
    return _submit(ranchId, operationId, _entries(ranchId), body);
  }

  @override
  Future<FinanceSaveResult> addPayment({
    required FinanceEntry entry,
    required DateTime paymentDate,
    required double amountMxn,
    String? reference,
    String? receiptId,
    required String operationId,
  }) async {
    if (!amountMxn.isFinite ||
        amountMxn <= 0 ||
        (amountMxn * 100 - (amountMxn * 100).round()).abs() > 0.000001 ||
        amountMxn > entry.outstandingAmountMxn + 0.000001) {
      return FinanceSaveFailed(
        FinanceFailed(
          message: const UserMessage(
            title:
                'El abono debe ser positivo y no superar el saldo pendiente.',
            action: 'Revisa el importe antes de continuar.',
          ),
        ),
      );
    }
    final body = <String, Object?>{
      'operation_id': operationId,
      'client_operation_id': operationId,
      'fecha_pago': _date(paymentDate),
      'importe_mxn': amountMxn,
      if (reference?.trim().isNotEmpty == true) 'referencia': reference!.trim(),
      if (receiptId?.trim().isNotEmpty == true)
        'comprobante_id': receiptId!.trim(),
    };
    final path = '${_entries(entry.ranchId)}${entry.id}/payments/';
    return _submit(
      entry.ranchId,
      operationId,
      path,
      body,
      payment: true,
      source: entry,
    );
  }

  Future<FinanceSaveResult> _submit(
    String ranchId,
    String operationId,
    String path,
    Map<String, Object?> body, {
    bool payment = false,
    FinanceEntry? source,
  }) async {
    final result = await _client.post(path, body: body);
    if (result is ApiSuccess) {
      final data = result.data;
      final entry = FinanceEntry.tryParse(
        payment && data is Map<String, Object?> && data['entry'] != null
            ? data['entry']
            : data,
        ranchId: ranchId,
      );
      if (entry != null) return FinanceSaveAccepted(entry, operationId);
      // Payment endpoints may return a Pago resource; retain the server
      // entry identity and let the caller reload the authoritative balance.
      if (payment && source != null) {
        return FinanceSaveAccepted(source, operationId);
      }
      return FinanceSaveFailed(
        FinanceFailed(
          message: const UserMessage(
            title: 'El servidor recibió el movimiento, pero no se pudo leer su resultado.',
            action: 'Actualiza la lista antes de volver a capturarlo.',
          ),
          supportReference: result.requestId,
        ),
      );
    }
    return FinanceSaveFailed(_failed(result));
  }

  @override
  Future<ReceiptLookupResult> lookup(String operationId) =>
      _receipts.lookup(operationId);

  static String _date(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static FinanceFailed _failed(ApiResult result) {
    final failure = result is ApiFailure
        ? result
        : const ApiOutOfContract(
            statusCode: 0,
            problem: ApiContractProblem.unrecognizedJson,
            requestId: null,
          );
    return FinanceFailed(
      message: describeApiFailure(failure),
      supportReference: failure.requestId,
    );
  }

  /// Allocated once per user intent and supplied unchanged to every retry.
  static String newIntentId() => newOperationId();
}
