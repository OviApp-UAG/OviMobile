import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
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
  FinanceEntryDraft? lastDraft;
  bool loseNextCreateResponse = false;
  final List<String> creates = [];
  final List<String> receiptQueries = [];
  List<FinancePeriod> periodList = const [
    FinancePeriod(
      id: 'period-1',
      period: '2026-11',
      status: 'OPEN',
      version: 1,
    ),
  ];
  int budgetCalls = 0;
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
    creates.add(operationId);
    if (loseNextCreateResponse) {
      loseNextCreateResponse = false;
      return const FinanceSaveFailed(
        FinanceFailed(
          message: UserMessage(title: 'Sin respuesta.', action: 'Reintenta.'),
        ),
      );
    }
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
    String? receiptId,
    required String operationId,
  }) async {
    lastOperationId = operationId;
    lastPaymentAmount = amountMxn;
    lastPaymentDate = paymentDate;
    return FinanceSaveAccepted(entry, operationId);
  }

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async {
    receiptQueries.add(operationId);
    return const ReceiptAbsent();
  }

  @override
  Future<FinanceResult> cashReport({
    required String ranchId,
    required String from,
    required String to,
  }) async => const FinanceCashLoaded(
    FinanceCashReport(
      period: '2026-11',
      scope: 'Rancho',
      incomeCollectedMxn: 10000,
      expensesPaidMxn: 4700,
      availableBalanceMxn: 5300,
    ),
  );
  @override
  Future<List<FinancePeriod>> periods({required String ranchId}) async =>
      periodList;
  @override
  Future<FinanceOperationResult> feedBudget({
    required String ranchId,
    required FeedBudgetQuery query,
  }) async {
    budgetCalls++;
    return const FinanceOperationResult(
      succeeded: true,
      data: {'costo_previsto_mxn': 760.00},
    );
  }

  @override
  Future<FinanceOperationResult> preparePeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  }) async => const FinanceOperationResult(succeeded: true);
  @override
  Future<FinanceOperationResult> closePeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  }) async => const FinanceOperationResult(succeeded: true);
  @override
  Future<FinanceOperationResult> reopenPeriod({
    required String ranchId,
    required FinancePeriod period,
    required String reason,
    required String operationId,
  }) async => const FinanceOperationResult(succeeded: true);
  @override
  Future<FinanceOperationResult> compensatingAdjustment({
    required FinanceEntry entry,
    required double amountMxn,
    required String reason,
    required String operationId,
  }) async => const FinanceOperationResult(succeeded: true);
}

void _useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
}

void main() {
  testWidgets('encargado can prepare but cannot definitively close', (
    tester,
  ) async {
    _useTallViewport(tester);
    final service = _Service();
    final session = SessionController()
      ..establish(
        account: const Account(id: 'account-a', name: 'A'),
        memberships: [
          RanchMembership(
            ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
            profile: 'WORKER',
            permissions: const [
              'finance.view',
              'finance.capture',
              'finance.close',
            ],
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
    expect(find.text('Preparar / revisar'), findsOneWidget);
    expect(find.text('Cerrar definitivamente'), findsNothing);
  });

  testWidgets('owner without a live connection cannot close or reopen', (
    tester,
  ) async {
    _useTallViewport(tester);
    final service = _Service();
    service.periodList = const [
      FinancePeriod(
        id: 'period-1',
        period: '2026-11',
        status: 'CLOSED',
        version: 2,
      ),
    ];
    final session = SessionController()
      ..establish(
        account: const Account(id: 'account-a', name: 'A'),
        memberships: [
          RanchMembership(
            ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
            profile: 'OWNER',
            permissions: const ['finance.view', 'finance.close'],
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
    expect(find.text('Cerrar definitivamente'), findsNothing);
    expect(find.text('Autorizar reapertura'), findsNothing);
    expect(
      find.text('Cierre, reapertura y ajustes requieren conexión con OviAPI.'),
      findsOneWidget,
    );
  });

  testWidgets('renders the 760 MXN feed amount as a scoped forecast', (
    tester,
  ) async {
    _useTallViewport(tester);
    final service = _Service();
    final session = SessionController()
      ..establish(
        account: const Account(id: 'account-a', name: 'A'),
        memberships: [
          RanchMembership(
            ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
            profile: 'OWNER',
            permissions: const ['finance.view'],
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
    await tester.tap(find.text('Consultar alimento previsto'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'ID de fórmula'),
      'formula-a',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'IDs de animales separados por coma'),
      'animal-1, animal-2',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Desde (AAAA-MM-DD)'),
      '2026-11-04',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Hasta (AAAA-MM-DD)'),
      '2026-11-08',
    );
    await tester.tap(find.text('Consultar'));
    await tester.pumpAndSettle();
    expect(service.budgetCalls, 1);
    expect(find.textContaining('760.00 MXN'), findsOneWidget);
    expect(find.textContaining('2026-11-04 a 2026-11-08'), findsOneWidget);
    expect(
      find.textContaining('alcance: rancho, 2 animales seleccionados'),
      findsOneWidget,
    );
    expect(find.textContaining('no consumo ni pago observado'), findsOneWidget);
  });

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
      final service = _Service()..loseNextCreateResponse = true;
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
      final page = MaterialApp(
        home: SessionScope(
          controller: session,
          child: FinanceServiceScope(
            service: service,
            child: const FinancesPage(),
          ),
        ),
      );
      await tester.pumpWidget(page);
      await tester.pumpAndSettle();
      expect(find.textContaining('5300.00'), findsOneWidget);
      expect(find.textContaining('no es utilidad neta'), findsWidgets);
      expect(
        find.text('Caja · periodo 2026-11 · alcance: Rancho'),
        findsOneWidget,
      );
      expect(find.textContaining('alcance: Rancho'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Registrar cobro, pago o compromiso'),
        180,
        scrollable: find.byType(Scrollable).last,
      );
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
      final create = find.widgetWithText(
        FilledButton,
        'Registrar cobro, pago o compromiso',
      );
      expect(tester.widget<FilledButton>(create).onPressed, isNull);
      expect(service.creates, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(page);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        create,
        180,
        scrollable: find.byType(Scrollable).last,
      );
      expect(tester.widget<FilledButton>(create).onPressed, isNull);
      await tester.ensureVisible(find.text('Consultar y reintentar'));
      await tester.tap(find.text('Consultar y reintentar'));
      await tester.pumpAndSettle();
      expect(service.receiptQueries, [service.creates.first]);
      expect(service.creates, [service.creates.first, service.creates.first]);
      expect(tester.widget<FilledButton>(create).onPressed, isNotNull);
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
      await tester.drag(find.byType(ListView).last, const Offset(0, -800));
      await tester.pumpAndSettle();
      expect(find.text('Cobro A'), findsOneWidget);
      expect(find.text('Cobro B'), findsNothing);
      session.selectRanch('ranch-b');
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -800));
      await tester.pumpAndSettle();
      expect(find.text('Cobro A'), findsNothing);
      expect(find.text('Cobro B'), findsOneWidget);
      expect(find.textContaining('10000.00'), findsNothing);
    },
  );

  testWidgets('sale proposal requires manual payment date and amount', (
    tester,
  ) async {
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
    await tester.scrollUntilVisible(
      find.text('Propuesta de venta'),
      180,
      scrollable: find.byType(Scrollable).last,
    );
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
    await tester.tap(find.text('Confirmar pago'));
    await tester.pumpAndSettle();
    expect(service.lastPaymentAmount, 250.5);
    expect(service.lastPaymentDate, DateTime(2026, 11, 12));
    expect(service.lastOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });
}
