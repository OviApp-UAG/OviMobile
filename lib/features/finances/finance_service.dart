import 'package:material_ui/material_ui.dart';

import '../../api/operation_receipts.dart';
import 'finance_models.dart';

abstract interface class FinanceService {
  Future<FinanceResult> listEntries({required String ranchId});
  Future<FinanceSaveResult> createEntry({
    required String ranchId,
    required FinanceEntryDraft draft,
    required String operationId,
  });
  Future<FinanceSaveResult> addPayment({
    required FinanceEntry entry,
    required DateTime paymentDate,
    required double amountMxn,
    String? reference,
    String? receiptId,
    required String operationId,
  });
  Future<ReceiptLookupResult> lookup(String operationId);
  Future<FinanceResult> cashReport({
    required String ranchId,
    required String from,
    required String to,
  });
  Future<List<FinancePeriod>> periods({required String ranchId});
  Future<FinanceOperationResult> feedBudget({
    required String ranchId,
    required FeedBudgetQuery query,
  });
  Future<FinanceOperationResult> preparePeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  });
  Future<FinanceOperationResult> closePeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  });
  Future<FinanceOperationResult> reopenPeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  });
  Future<FinanceOperationResult> compensatingAdjustment({
    required String ranchId,
    required FinancePeriod period,
    required String entryId,
    required FinanceEntryDraft draft,
    required String reason,
    required String operationId,
  });
}

class FinanceServiceScope extends InheritedWidget {
  const FinanceServiceScope({
    super.key,
    required this.service,
    required super.child,
  });
  final FinanceService? service;
  static FinanceService? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<FinanceServiceScope>()
      ?.service;
  @override
  bool updateShouldNotify(FinanceServiceScope oldWidget) =>
      !identical(service, oldWidget.service);
}
