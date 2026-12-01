import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/finances/finance_models.dart';

void main() {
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
