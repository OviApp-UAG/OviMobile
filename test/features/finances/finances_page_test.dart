import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/features/finances/finance_models.dart';
import 'package:ovimobile/features/finances/finance_service.dart';
import 'package:ovimobile/features/finances/finances_page.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

final class _Service implements FinanceService {
  final Map<String, List<FinanceEntry>> byRanch = {};
  int listCalls = 0;
  String? lastOperationId;
  double? lastPaymentAmount;
  DateTime? lastPaymentDate;
  String? lastPaymentReference;
  FinanceEntryDraft? lastDraft;
  @override
  Future<FinanceResult> listEntries({required String ranchId}) async {
    listCalls++;
    return FinanceLoaded(byRanch[ranchId] ?? const []);
  }

  @override
  Future<FinanceSaveResult> createEntry({
    required String ranchId,
    required FinanceEntryDraft draft,
    required String operationId,
  }) async {
    lastOperationId = operationId;
    lastDraft = draft;
    final entry = FinanceEntry(
      id: operationId,
      ranchId: ranchId,
      type: draft.type,
      categoryCode: draft.category.code,
      description: draft.description,
      eventDate: draft.eventDate,
      amountMxn: draft.amountMxn,
      paidAmountMxn: draft.status == FinancePaymentState.paid
          ? draft.amountMxn
          : 0,
      outstandingAmountMxn: draft.status == FinancePaymentState.paid
          ? 0
          : draft.amountMxn,
      paymentState: draft.status,
      paymentDate: draft.paymentDate,
      reference: draft.reference,
    );
    byRanch.putIfAbsent(ranchId, () => []).add(entry);
    return FinanceSaveAccepted(entry, operationId);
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
    lastOperationId = operationId;
    lastPaymentAmount = amountMxn;
    lastPaymentDate = paymentDate;
    lastPaymentReference = reference;
    return FinanceSaveAccepted(entry, operationId);
  }

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async =>
      const ReceiptAbsent();
}

void main() {
  testWidgets(
    'blocks users without finance.view without loading or exposing amounts',
    (tester) async {
      final service = _Service();
      final session = SessionController()
        ..establish(
          account: const Account(id: 'account-a', name: 'A'),
          memberships: [
            RanchMembership(
              ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
              profile: 'WORKER',
              permissions: const ['animals.view'],
              status: MembershipStatus.active,
            ),
          ],
        );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionScope(
            controller: session,
            child: FinanceServiceScope(
              service: service,
              child: const FinancesPage(),
            ),
          ),
        ),
      );
      expect(
        find.text('Tu vínculo no permite consultar finanzas.'),
        findsOneWidget,
      );
      expect(find.textContaining('10000'), findsNothing);
      expect(service.listCalls, 0);
    },
  );

  testWidgets(
    'captures and displays an MXN payment with separate event and payment dates',
    (tester) async {
      final service = _Service();
      final session = SessionController()
        ..establish(
          account: const Account(id: 'account-a', name: 'A'),
          memberships: [
            RanchMembership(
              ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
              profile: 'OWNER',
              permissions: const ['finance.view', 'finance.manage'],
              status: MembershipStatus.active,
            ),
          ],
        );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionScope(
            controller: session,
            child: FinanceServiceScope(
              service: service,
              child: const FinancesPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Registrar cobro, pago o compromiso'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<FinanceCategory>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Servicios').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Descripción'),
        'Servicio de esquila',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Fecha del hecho (AAAA-MM-DD)'),
        '2026-11-04',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Importe (MXN)'),
        '10000.00',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Referencia o contraparte (opcional)'),
        'REC-10',
      );
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Fecha real de cobro/pago (AAAA-MM-DD)'),
        '2026-11-12',
      );
      await tester.tap(find.text('Revisar y guardar'));
      await tester.pumpAndSettle();
      expect(service.lastDraft?.eventDate, DateTime(2026, 11, 4));
      expect(service.lastDraft?.paymentDate, DateTime(2026, 11, 12));
      expect(service.lastDraft?.amountMxn, 10000);
      expect(service.lastDraft?.status, FinancePaymentState.paid);
      expect(service.lastOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(find.text('Servicio de esquila'), findsOneWidget);
      expect(find.text('Cobrado'), findsOneWidget);
    },
  );

  testWidgets(
    'changing ranch replaces the visible list with only its scoped entries',
    (tester) async {
      final service = _Service();
      FinanceEntry entry(String ranch, String description, double amount) =>
          FinanceEntry(
            id: description,
            ranchId: ranch,
            type: FinanceType.income,
            categoryCode: 'SERVICES',
            description: description,
            eventDate: DateTime(2026, 11, 4),
            amountMxn: amount,
            paidAmountMxn: 0,
            outstandingAmountMxn: amount,
            paymentState: FinancePaymentState.pending,
          );
      service.byRanch['ranch-a'] = [entry('ranch-a', 'Cobro A', 10000)];
      service.byRanch['ranch-b'] = [entry('ranch-b', 'Cobro B', 250)];
      final session = SessionController()
        ..establish(
          account: const Account(id: 'account-a', name: 'A'),
          memberships: [
            for (final ranch in ['ranch-a', 'ranch-b'])
              RanchMembership(
                ranch: Ranch(
                  id: ranch,
                  name: ranch == 'ranch-a' ? 'Rancho A' : 'Rancho B',
                ),
                profile: 'OWNER',
                permissions: const ['finance.view'],
                status: MembershipStatus.active,
              ),
          ],
          activeRanchId: 'ranch-a',
        );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionScope(
            controller: session,
            child: FinanceServiceScope(
              service: service,
              child: const FinancesPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cobro A'), findsOneWidget);
      expect(find.text('Cobro B'), findsNothing);
      session.selectRanch('ranch-b');
      await tester.pumpAndSettle();
      expect(find.text('Cobro A'), findsNothing);
      expect(find.text('Cobro B'), findsOneWidget);
      expect(find.textContaining('10000.00'), findsNothing);
    },
  );

  testWidgets(
    'sale proposal requires manual payment date, amount, and reference',
    (tester) async {
      final service = _Service();
      service.byRanch['ranch-a'] = [
        FinanceEntry(
          id: 'entry-sale',
          ranchId: 'ranch-a',
          type: FinanceType.income,
          categoryCode: 'ANIMAL_SALE',
          description: 'Venta confirmada',
          eventDate: DateTime(2026, 11, 4),
          amountMxn: 1000,
          paidAmountMxn: 0,
          outstandingAmountMxn: 1000,
          paymentState: FinancePaymentState.pending,
          originSaleId: 'sale-1',
          isProposal: true,
        ),
      ];
      final session = SessionController()
        ..establish(
          account: const Account(id: 'account-a', name: 'A'),
          memberships: [
            RanchMembership(
              ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
              profile: 'OWNER',
              permissions: const ['finance.view', 'finance.manage'],
              status: MembershipStatus.active,
            ),
          ],
        );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionScope(
            controller: session,
            child: FinanceServiceScope(
              service: service,
              child: const FinancesPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Propuesta de venta'), findsOneWidget);
      await tester.tap(find.text('Confirmar cobro'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Importe recibido/pagado (MXN)'),
        '250.50',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Fecha real de pago (AAAA-MM-DD)'),
        '2026-11-12',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Referencia/comprobante (opcional)'),
        'REC-44',
      );
      await tester.tap(find.text('Confirmar pago'));
      await tester.pumpAndSettle();
      expect(service.lastPaymentAmount, 250.5);
      expect(service.lastPaymentDate, DateTime(2026, 11, 12));
      expect(service.lastPaymentReference, 'REC-44');
      expect(service.lastOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
    },
  );
}
