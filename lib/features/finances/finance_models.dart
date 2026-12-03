/// Modelos financieros del rancho activo (API-049, RF-18).
library;

import '../../api/user_messages.dart';
import '../animals/animal_fields.dart' show CalendarDate;

enum FinanceType { income, expense }

enum FinancePaymentState { pending, paid }

enum FinanceCategory {
  animalSale('ANIMAL_SALE', 'Venta de animales', FinanceType.income),
  productSale('PRODUCT_SALE', 'Venta de productos', FinanceType.income),
  services('SERVICES', 'Servicios', FinanceType.income),
  support('SUPPORT', 'Apoyos', FinanceType.income),
  otherIncome('OTHER_INCOME', 'Otros ingresos', FinanceType.income),
  feed('FEED', 'Alimentación', FinanceType.expense),
  animalPurchase('ANIMAL_PURCHASE', 'Compra de animales', FinanceType.expense),
  health('MEDICINE_HEALTH', 'Medicamentos y sanidad', FinanceType.expense),
  labor('LABOR', 'Mano de obra', FinanceType.expense),
  transport('TRANSPORT', 'Transporte', FinanceType.expense),
  maintenance('MAINTENANCE', 'Mantenimiento', FinanceType.expense),
  servicesExpense('SERVICES', 'Servicios', FinanceType.expense),
  equipment('INVESTMENT_EQUIPMENT', 'Inversión y equipo', FinanceType.expense);

  const FinanceCategory(this.code, this.label, this.type);
  final String code;
  final String label;
  final FinanceType type;

  static FinanceCategory? parse(String code, FinanceType type) {
    for (final value in values) {
      if (value.code == code && value.type == type) return value;
    }
    return null;
  }
}

/// Inmutable; los valores monetarios viajan como decimal y se validan a centavos.
final class FinanceEntry {
  const FinanceEntry({
    required this.id,
    required this.ranchId,
    required this.type,
    required this.categoryCode,
    required this.description,
    required this.eventDate,
    required this.amountMxn,
    required this.paidAmountMxn,
    required this.outstandingAmountMxn,
    required this.paymentState,
    this.paymentDate,
    this.reference,
    this.receiptId,
    this.originSaleId,
    this.periodId,
    this.version,
    this.isAdjustment = false,
    this.isProposal = false,
    this.allocations = const [],
  });

  final String id;
  final String ranchId;
  final FinanceType type;
  final String categoryCode;
  final String description;
  final DateTime eventDate;
  final double amountMxn;
  final double paidAmountMxn;
  final double outstandingAmountMxn;
  final FinancePaymentState paymentState;
  final DateTime? paymentDate;
  final String? reference;
  final String? receiptId;
  final String? originSaleId;
  final String? periodId;
  final int? version;
  final bool isAdjustment;
  final bool isProposal;
  final List<FinanceAllocation> allocations;

  String get statusLabel => switch (paymentState) {
    FinancePaymentState.pending => 'Pendiente',
    FinancePaymentState.paid =>
      type == FinanceType.income ? 'Cobrado' : 'Pagado',
  };

  static FinanceEntry? tryParse(Object? value, {required String ranchId}) {
    if (value is! Map<String, Object?>) return null;
    final id = value['id'];
    final rawRanch = value['ranch_id'];
    final typeCode = value['tipo'];
    final category = value['categoria_codigo'];
    final description = value['descripcion'];
    final event = DateTime.tryParse('${value['fecha_hecho'] ?? ''}');
    final type = switch (typeCode) {
      'INCOME' => FinanceType.income,
      'EXPENSE' => FinanceType.expense,
      _ => null,
    };
    final amount = _number(value['importe_mxn']);
    final paid =
        _number(value['paid_amount_mxn']) ??
        (value['estado_pago'] == 'PAID' ? amount : 0);
    final outstanding =
        _number(value['outstanding_amount_mxn']) ??
        ((amount ?? 0) - (paid ?? 0));
    if (id is! String ||
        rawRanch is! String ||
        rawRanch != ranchId ||
        type == null ||
        category is! String ||
        description is! String ||
        event == null ||
        amount == null ||
        paid == null) {
      return null;
    }
    final state = switch (value['estado_pago']) {
      'PENDING' => FinancePaymentState.pending,
      'PAID' => FinancePaymentState.paid,
      _ => null,
    };
    final paymentDate = value['fecha_pago'] == null
        ? null
        : DateTime.tryParse('${value['fecha_pago']}');
    if (state == null ||
        (state == FinancePaymentState.paid && paymentDate == null)) {
      return null;
    }
    final rawAllocations = value['reparto'];
    final allocations = <FinanceAllocation>[];
    if (rawAllocations is Map<String, Object?> &&
        rawAllocations['miembros'] is List<Object?>) {
      for (final member in rawAllocations['miembros'] as List<Object?>) {
        if (member is! Map<String, Object?>) continue;
        final amount = _number(member['importe_mxn']);
        if (amount == null) continue;
        allocations.add(
          FinanceAllocation(
            label: member['animal_id'] != null
                ? 'Asignación por ovino'
                : member['lote_id'] != null
                ? 'Asignación por lote'
                : 'Asignación',
            amountMxn: amount,
          ),
        );
      }
    }
    return FinanceEntry(
      id: id,
      ranchId: ranchId,
      type: type,
      categoryCode: category,
      description: description,
      eventDate: event,
      amountMxn: amount,
      paidAmountMxn: paid,
      outstandingAmountMxn: outstanding,
      paymentState: state,
      paymentDate: paymentDate,
      reference: switch (value['contraparte']) {
        {'nombre': final String name} => name,
        final String legacy => legacy,
        _ => value['referencia'] as String?,
      },
      receiptId: value['comprobante_id'] as String?,
      originSaleId:
          value['origin_sale_id'] as String? ?? value['movement_id'] as String?,
      periodId: switch (value['period_id']) {
        final String id => id,
        _ => null,
      },
      version: switch (value['version']) {
        final int version when version > 0 => version,
        _ => null,
      },
      isAdjustment: value['adjusts_entry_id'] != null,
      isProposal:
          value['is_proposal'] == true ||
          value['source'] == 'SALE_PROPOSAL' ||
          value['es_propuesta'] == true,
      allocations: allocations,
    );
  }
}

final class FinanceAllocation {
  const FinanceAllocation({required this.label, required this.amountMxn});
  final String label;
  final double amountMxn;
}

/// Totales del informe de caja, conservando su periodo y alcance.
final class FinanceCashReport {
  const FinanceCashReport({
    required this.period,
    required this.scope,
    required this.incomeCollectedMxn,
    required this.expensesPaidMxn,
    required this.availableBalanceMxn,
    this.investmentMxn,
    this.operatingExpensesMxn,
    this.pendingCommitmentsMxn = 0,
  });
  final String period;
  final String scope;
  final double incomeCollectedMxn;
  final double expensesPaidMxn;
  final double availableBalanceMxn;
  final double? investmentMxn;
  final double? operatingExpensesMxn;
  final double pendingCommitmentsMxn;

  static FinanceCashReport? tryParse(Object? value) {
    if (value is! Map<String, Object?>) return null;
    if (value.containsKey('result_type')) {
      return _parseCashFlow(value);
    }
    final period = value['periodo'] ?? value['period'];
    final scope = value['alcance'] ?? value['scope'];
    final balance = _number(value['saldo_caja_mxn'] ?? value['saldo_mxn']);
    final income = _number(
      value['cobros_mxn'] ?? value['ingresos_cobrados_mxn'],
    );
    final expenses = _number(
      value['pagos_mxn'] ?? value['egresos_pagados_mxn'],
    );
    if (period is! String ||
        scope is! String ||
        balance == null ||
        income == null ||
        expenses == null) {
      return null;
    }
    return FinanceCashReport(
      period: period,
      scope: scope,
      incomeCollectedMxn: income,
      expensesPaidMxn: expenses,
      availableBalanceMxn: balance,
      investmentMxn: _number(
        value['inversion_mxn'] ??
            value['inversion_equipo_mxn'] ??
            value['inversion_pagada_mxn'],
      ),
      operatingExpensesMxn: _number(
        value['gastos_operativos_mxn'] ?? value['egresos_operativos_mxn'],
      ),
      pendingCommitmentsMxn: _number(value['compromisos_pendientes_mxn']) ?? 0,
    );
  }

  static FinanceCashReport? _parseCashFlow(Map<String, Object?> value) {
    final from = CalendarDate.tryParse(value['fecha_desde']);
    final to = CalendarDate.tryParse(value['fecha_hasta']);
    final income = _number(value['cobros_confirmados_mxn']);
    final expenses = _number(value['pagos_confirmados_total_mxn']);
    final balance = _number(value['saldo_caja_mxn']);
    final investments = _number(value['pagos_inversion_confirmados_mxn']);
    final operatingExpenses = _number(
      value['pagos_operativos_confirmados_mxn'],
    );
    final commitments = _number(value['compromisos_por_pagar_mxn']);
    if (value['result_type'] != 'CASH_FLOW_ONLY' ||
        value['is_net_profit'] != false ||
        value['moneda'] != 'MXN' ||
        from == null ||
        to == null ||
        to.isBefore(from) ||
        income == null ||
        expenses == null ||
        balance == null ||
        investments == null ||
        operatingExpenses == null ||
        commitments == null) {
      return null;
    }
    return FinanceCashReport(
      period: '${from.toWire()} a ${to.toWire()}',
      scope: 'Rancho',
      incomeCollectedMxn: income,
      expensesPaidMxn: expenses,
      availableBalanceMxn: balance,
      investmentMxn: investments,
      operatingExpensesMxn: operatingExpenses,
      pendingCommitmentsMxn: commitments,
    );
  }
}

final class FinancePeriod {
  const FinancePeriod({
    required this.id,
    required this.period,
    required this.status,
    required this.version,
  });
  final String id;
  final String period;
  final String status;
  final int version;
  String get statusLabel => switch (status) {
    'DRAFT' => 'Borrador',
    'OPEN' => 'Abierto',
    'PREPARED' => 'Preparado',
    'CLOSED' => 'Cerrado',
    _ => 'Estado pendiente de consultar',
  };
  static FinancePeriod? tryParse(Object? value) {
    if (value is! Map<String, Object?> ||
        value['id'] is! String ||
        value['periodo'] is! String ||
        value['status'] is! String ||
        value['version'] is! int) {
      return null;
    }
    return FinancePeriod(
      id: value['id'] as String,
      period: value['periodo'] as String,
      status: value['status'] as String,
      version: value['version'] as int,
    );
  }
}

final class FeedBudgetQuery {
  const FeedBudgetQuery({
    required this.formulaId,
    required this.formulaVersion,
    required this.animalIds,
    required this.from,
    required this.to,
  });
  final String formulaId;
  final int formulaVersion;
  final List<String> animalIds;
  final DateTime from;
  final DateTime to;
}

final class FinanceOperationResult {
  const FinanceOperationResult({
    required this.succeeded,
    this.message,
    this.data,
  });
  final bool succeeded;
  final String? message;
  final Object? data;
}

final class FinanceCapabilities {
  const FinanceCapabilities({
    required this.profile,
    required this.permissions,
    required this.online,
  });
  final String profile;
  final Set<String> permissions;
  final bool online;
  bool get canPrepare =>
      profile == 'WORKER' && permissions.contains('finance.capture');
  bool get canCloseOrAdjust =>
      profile == 'OWNER' && permissions.contains('finance.close') && online;
  bool get canPrepareNow => canPrepare && online;
}

double? _number(Object? value) => switch (value) {
  num n when n.isFinite => n.toDouble(),
  String s => switch (double.tryParse(s)) {
    final n? when n.isFinite => n,
    _ => null,
  },
  _ => null,
};

/// Datos validados antes de asignar operation_id y congelar un envío.
final class FinanceEntryDraft {
  const FinanceEntryDraft({
    required this.type,
    required this.category,
    required this.description,
    required this.eventDate,
    required this.amountMxn,
    required this.status,
    this.paymentDate,
    this.reference,
    this.receiptId,
    this.originSaleId,
  });
  final FinanceType type;
  final FinanceCategory category;
  final String description;
  final DateTime eventDate;
  final double amountMxn;
  final FinancePaymentState status;
  final DateTime? paymentDate;
  final String? reference;
  final String? receiptId;
  final String? originSaleId;

  String? validate() {
    if (category.type != type) {
      return 'Elige una categoría compatible con el movimiento.';
    }
    if (description.trim().isEmpty) {
      return 'Escribe una descripción.';
    }
    final counterpartyLength = reference?.trim().runes.length ?? 0;
    if (counterpartyLength == 1 || counterpartyLength > 120) {
      return 'Escribe una contraparte de 2 a 120 caracteres.';
    }
    if (!amountMxn.isFinite ||
        amountMxn <= 0 ||
        (amountMxn * 100 - (amountMxn * 100).round()).abs() > 0.000001) {
      return 'El importe debe ser mayor que cero y tener hasta dos decimales.';
    }
    if (status == FinancePaymentState.paid && paymentDate == null) {
      return 'Indica la fecha real del cobro o pago.';
    }
    return null;
  }
}

sealed class FinanceResult {
  const FinanceResult();
}

final class FinanceLoaded extends FinanceResult {
  FinanceLoaded(Iterable<FinanceEntry> entries)
    : entries = List.unmodifiable(entries);
  final List<FinanceEntry> entries;
}

final class FinanceCashLoaded extends FinanceResult {
  const FinanceCashLoaded(this.report);
  final FinanceCashReport report;
}

final class FinanceFailed extends FinanceResult {
  const FinanceFailed({required this.message, this.supportReference});
  final UserMessage message;
  final String? supportReference;
}

final class FinanceSaved extends FinanceResult {
  const FinanceSaved(this.entry, {required this.operationId});
  final FinanceEntry entry;

  /// Reused unchanged for receipt lookup/retry of this intent.
  final String operationId;
}

sealed class FinanceSaveResult {
  const FinanceSaveResult();
}

final class FinanceSaveAccepted extends FinanceSaveResult {
  const FinanceSaveAccepted(this.entry, this.operationId);
  final FinanceEntry entry;
  final String operationId;
}

final class FinanceSaveFailed extends FinanceSaveResult {
  const FinanceSaveFailed(this.failure, {this.outcomeUnknown = true});
  final FinanceFailed failure;
  final bool outcomeUnknown;
}
