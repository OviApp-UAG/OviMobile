import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/finances/finance_models.dart';

void main() {
  test('A-20 cash and planned feed remain distinct and scoped', () {
    final report = FinanceCashReport.tryParse({
      'periodo': '2026-11',
      'alcance': 'Rancho',
      'cobros_mxn': 10000.00,
      'pagos_mxn': 4700.00,
      'saldo_caja_mxn': 5300.00,
      'inversion_mxn': 0,
      'gastos_operativos_mxn': 4700.00,
    });
    expect(report, isNotNull);
    expect(report!.availableBalanceMxn, 5300.00);
    expect(report.period, '2026-11');
    expect(report.scope, 'Rancho');
    const plannedFeed = 2 * 7.60 * 10 * 5;
    expect(plannedFeed, 760.00);
    expect(report.availableBalanceMxn, isNot(plannedFeed));
  });

  test('reads the consolidated cash contract as cash flow in pesos', () {
    final payload = <String, Object?>{
      'fecha_desde': '2026-04-01',
      'fecha_hasta': '2026-04-30',
      'moneda': 'MXN',
      'cobros_confirmados_mxn': '10700.00',
      'pagos_operativos_confirmados_mxn': '4700.00',
      'pagos_inversion_confirmados_mxn': '700.00',
      'pagos_confirmados_total_mxn': '5400.00',
      'saldo_caja_mxn': '5300.00',
      'compromisos_por_cobrar_mxn': '300.00',
      'compromisos_por_pagar_mxn': '900.00',
      'result_type': 'CASH_FLOW_ONLY',
      'is_net_profit': false,
    };
    final report = FinanceCashReport.tryParse(payload)!;
    expect(report.period, '2026-04-01 a 2026-04-30');
    expect(report.scope, 'Rancho');
    expect(report.incomeCollectedMxn, 10700);
    expect(report.expensesPaidMxn, 5400);
    expect(report.availableBalanceMxn, 5300);
    expect(report.pendingCommitmentsMxn, 900);
    expect(report.operatingExpensesMxn, 4700);
    expect(report.investmentMxn, 700);
    expect(
      FinanceCashReport.tryParse({...payload, 'is_net_profit': true}),
      isNull,
    );
    expect(
      FinanceCashReport.tryParse({...payload, 'fecha_hasta': '2026-04-31'}),
      isNull,
    );
    expect(
      FinanceCashReport.tryParse({...payload, 'saldo_caja_mxn': 'NaN'}),
      isNull,
    );
  });

  test(
    'role and connection capabilities gate close and compensating changes',
    () {
      const worker = FinanceCapabilities(
        profile: 'WORKER',
        permissions: {'finance.capture', 'finance.view'},
        online: true,
      );
      expect(worker.canPrepare, isTrue);
      expect(worker.canCloseOrAdjust, isFalse);
      const ownerOffline = FinanceCapabilities(
        profile: 'OWNER',
        permissions: {'finance.close', 'finance.view'},
        online: false,
      );
      expect(ownerOffline.canCloseOrAdjust, isFalse);
      const ownerOnline = FinanceCapabilities(
        profile: 'OWNER',
        permissions: {'finance.close', 'finance.view'},
        online: true,
      );
      expect(ownerOnline.canCloseOrAdjust, isTrue);
    },
  );

  group('FinanceEntryDraft', () {
    test('requires payment date only for a liquidated entry', () {
      final pending = FinanceEntryDraft(
        type: FinanceType.income,
        category: FinanceCategory.services,
        description: 'Servicio',
        eventDate: DateTime(2026, 11, 4),
        amountMxn: 10000,
        status: FinancePaymentState.pending,
      );
      expect(pending.validate(), isNull);
      expect(
        FinanceEntryDraft(
          type: FinanceType.income,
          category: FinanceCategory.services,
          description: 'Servicio',
          eventDate: DateTime(2026, 11, 4),
          amountMxn: 10000,
          status: FinancePaymentState.paid,
        ).validate(),
        contains('fecha real'),
      );
    });

    test('accepts MXN cents and rejects fractions smaller than a cent', () {
      final base = FinanceEntryDraft(
        type: FinanceType.expense,
        category: FinanceCategory.feed,
        description: 'Alimento',
        eventDate: DateTime(2026, 11, 5),
        amountMxn: 4700.25,
        status: FinancePaymentState.pending,
      );
      expect(base.validate(), isNull);
      expect(
        FinanceEntryDraft(
          type: FinanceType.expense,
          category: FinanceCategory.feed,
          description: 'Alimento',
          eventDate: DateTime(2026, 11, 5),
          amountMxn: 1.001,
          status: FinancePaymentState.pending,
        ).validate(),
        contains('dos decimales'),
      );
    });
  });

  test('parses entry and rejects a record scoped to another ranch', () {
    final json = <String, Object?>{
      'id': 'entry-a',
      'ranch_id': 'ranch-a',
      'tipo': 'INCOME',
      'categoria_codigo': 'SERVICES',
      'descripcion': 'Servicio',
      'fecha_hecho': '2026-11-04',
      'importe_mxn': '10000.00',
      'paid_amount_mxn': '3000.00',
      'outstanding_amount_mxn': '7000.00',
      'estado_pago': 'PENDING',
    };
    final entry = FinanceEntry.tryParse(json, ranchId: 'ranch-a')!;
    expect(entry.eventDate, DateTime(2026, 11, 4));
    expect(entry.statusLabel, 'Pendiente');
    expect(entry.outstandingAmountMxn, 7000);
    expect(FinanceEntry.tryParse(json, ranchId: 'ranch-b'), isNull);
  });
}
