/// Modelos financieros del rancho activo (API-049, RF-18).
library;

import '../../api/user_messages.dart';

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
  health('HEALTH', 'Medicamentos y sanidad', FinanceType.expense),
  labor('LABOR', 'Mano de obra', FinanceType.expense),
  transport('TRANSPORT', 'Transporte', FinanceType.expense),
  maintenance('MAINTENANCE', 'Mantenimiento', FinanceType.expense),
  servicesExpense('SERVICES', 'Servicios', FinanceType.expense),
  equipment('EQUIPMENT', 'Inversión y equipo', FinanceType.expense),
  otherExpense('OTHER_EXPENSE', 'Otros egresos', FinanceType.expense);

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
    this.isProposal = false,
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
  final bool isProposal;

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
      reference:
          value['contraparte'] as String? ?? value['referencia'] as String?,
      receiptId: value['comprobante_id'] as String?,
      originSaleId:
          value['origin_sale_id'] as String? ?? value['movement_id'] as String?,
      isProposal:
          value['source'] == 'SALE_PROPOSAL' || value['es_propuesta'] == true,
    );
  }
}

double? _number(Object? value) => switch (value) {
  num n when n.isFinite => n.toDouble(),
  String s => double.tryParse(s),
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
  const FinanceSaveFailed(this.failure);
  final FinanceFailed failure;
}
