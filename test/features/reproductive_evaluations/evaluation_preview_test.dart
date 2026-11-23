import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/reproductive_evaluations/evaluation_form.dart';
import 'package:ovimobile/features/reproductive_evaluations/evaluation_preview_page.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

const account = Account(id: 'cuenta-a', name: 'Cuenta ficticia A');
const ranchA = Ranch(id: 'rancho-a', name: 'Rancho ficticio A');
const ranchB = Ranch(id: 'rancho-b', name: 'Rancho ficticio B');
const scope = (
  accountId: 'cuenta-a',
  ranchId: 'rancho-a',
  animalId: 'animal-a',
);
const otherAnimal = (
  accountId: 'cuenta-a',
  ranchId: 'rancho-a',
  animalId: 'animal-b',
);
const otherRanch = (
  accountId: 'cuenta-a',
  ranchId: 'rancho-b',
  animalId: 'animal-a',
);
const professional = (id: 'profesional-a', name: 'Profesional ficticia A');
const professionalB = (id: 'profesional-b', name: 'Profesional ficticia B');
const professionalC = (id: 'profesional-c', name: 'Profesional de otra cuenta');
const professionals = <ScopedEvaluationProfessional>[
  (accountId: 'cuenta-a', ranchId: 'rancho-a', professional: professional),
  (accountId: 'cuenta-a', ranchId: 'rancho-b', professional: professionalB),
  (accountId: 'cuenta-b', ranchId: 'rancho-a', professional: professionalC),
];
const recordButton = 'Registrar evaluación de prueba';
const reviewButton = 'Agregar al historial de prueba';
const testRanchToday = '2026-02-11';
const futureDateError =
    'La fecha de una evaluación realizada no puede ser futura.';

ExampleEvaluation example(EvaluationScope scope, String observations) =>
    ExampleEvaluation(
      scope: scope,
      date: '2026-01-10',
      professional: professional,
      result: EvaluationResult.unfit,
      protocol: 'Referencia ficticia',
      observations: observations,
    );

void establish(
  SessionController session, {
  String profile = 'PRIVATE_VETERINARIAN',
  Account identity = account,
}) {
  session.establish(
    account: identity,
    activeRanchId: ranchA.id,
    memberships: [
      for (final ranch in [ranchA, ranchB])
        RanchMembership(
          ranch: ranch,
          profile: profile,
          permissions: const {'health.capture'},
          status: MembershipStatus.active,
        ),
    ],
  );
}

Finder field(EvaluationField field) => find.byKey(ValueKey(field));

Future<void> tapText(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> choose(
  WidgetTester tester,
  EvaluationField input,
  String label,
) async {
  await tester.ensureVisible(field(input));
  await tester.tap(field(input));
  await tester.pumpAndSettle();
  await tapText(tester, label);
}

Future<void> fill(
  WidgetTester tester, {
  String protocol = 'Protocolo ficticio B',
}) async {
  await tester.enterText(field(EvaluationField.date), '2026-02-11');
  await tester.enterText(field(EvaluationField.time), '12:30:00-06:00');
  await choose(tester, EvaluationField.professional, professional.name);
  await choose(tester, EvaluationField.result, 'No apta');
  await tester.enterText(field(EvaluationField.protocol), protocol);
  await tester.enterText(
    field(EvaluationField.observations),
    'Observación nueva',
  );
}

void main() {
  test('completed evaluations use the ranch calendar day', () {
    for (final date in ['2026-02-11', '2026-02-10', '2024-02-29']) {
      expect(
        EvaluationForm.dateError(date, testRanchToday),
        isNull,
        reason: date,
      );
    }
    expect(
      EvaluationForm.dateError('2026-02-12', testRanchToday),
      futureDateError,
    );
    expect(
      EvaluationForm.dateError('2026-02-29', testRanchToday),
      'Ingresa una fecha válida con formato AAAA-MM-DD.',
    );
    for (final reference in [null, '2026-02-30']) {
      expect(
        EvaluationForm.dateError('2026-02-10', reference),
        'No se pudo determinar el día actual del rancho.',
      );
    }
  });

  test('required inputs, calendar dates, protocol length and authorized professional', () {
    const empty = EvaluationForm(date: '', protocol: ' ', observations: '');
    expect(
      empty.validate(scope, professionals, ranchToday: testRanchToday).keys,
      unorderedEquals([
        EvaluationField.date,
        EvaluationField.professional,
        EvaluationField.result,
        EvaluationField.protocol,
        EvaluationField.observations,
      ]),
    );
    final invalid = EvaluationForm(
      date: '2025-02-29',
      professionalId: 'otro-ámbito',
      result: EvaluationResult.fit,
      protocol: 'a' * 1001,
      observations: 'Observación',
    );
    expect(
      invalid.validate(scope, professionals, ranchToday: testRanchToday).keys,
      unorderedEquals([
        EvaluationField.date,
        EvaluationField.professional,
        EvaluationField.protocol,
      ]),
    );
  });

  test('effective time is optional and requires a zone when supplied', () {
    for (final time in [
      '',
      '12:30:00Z',
      '12:30:00-06:00',
      '12:30:00',
      '24:00:00Z',
    ]) {
      final form = EvaluationForm(
        date: '2024-02-29',
        time: time,
        professionalId: professional.id,
        result: EvaluationResult.reevaluationRequired,
        protocol: ' ${'a' * 1000} ',
        observations: 'Observación',
      );
      expect(form.effectiveTime, time.isEmpty ? null : time);
      expect(
        form.validate(scope, professionals, ranchToday: testRanchToday).keys,
        time.isEmpty || time.endsWith('00-06:00') || time == '12:30:00Z'
            ? isEmpty
            : [EvaluationField.time],
      );
    }
  });

  test('observations require 1 to 1000 Unicode characters after trimming', () {
    for (final (observations, valid) in [
      ('', false),
      (' \t\n ', false),
      ('á', true),
      (' ${'🐑' * 1000} ', true),
      ('🐑' * 1001, false),
    ]) {
      final form = EvaluationForm(
        date: '2026-02-11',
        professionalId: professional.id,
        result: EvaluationResult.unfit,
        protocol: 'Referencia ficticia',
        observations: observations,
      );
      expect(
        form
            .validate(scope, professionals, ranchToday: testRanchToday)
            .containsKey(EvaluationField.observations),
        !valid,
      );
    }
  });

  test('responsable must belong to the current account and ranch', () {
    EvaluationForm form(String id) => EvaluationForm(
      date: '2026-02-11',
      professionalId: id,
      result: EvaluationResult.unfit,
      protocol: 'Referencia ficticia',
      observations: 'Observación',
    );
    expect(
      form(professional.id)
          .validate(scope, professionals, ranchToday: testRanchToday),
      isEmpty,
    );
    expect(
      form(professionalB.id)
          .validate(otherRanch, professionals, ranchToday: testRanchToday),
      isEmpty,
    );
    expect(
      form(professionalB.id)
          .validate(scope, professionals, ranchToday: testRanchToday)
          .keys,
      [EvaluationField.professional],
    );
    expect(
      form(professional.id)
          .validate(otherRanch, professionals, ranchToday: testRanchToday)
          .keys,
      [EvaluationField.professional],
    );
    expect(
      form(professionalC.id)
          .validate(scope, professionals, ranchToday: testRanchToday)
          .keys,
      [EvaluationField.professional],
    );
    expect(
      form(professional.id)
          .validate(scope, const [], ranchToday: testRanchToday)
          .keys,
      [EvaluationField.professional],
    );
  });

  late SessionController session;
  late ValueNotifier<EvaluationAccess> authorization;

  setUp(() {
    session = SessionController();
    establish(session);
    authorization = ValueNotifier(EvaluationAccess.professionalRegistration);
  });

  tearDown(() {
    authorization.dispose();
    session.dispose();
  });

  Future<void> mount(
    WidgetTester tester, {
    EvaluationScope current = scope,
    List<ScopedEvaluationProfessional> roster = professionals,
    RanchToday? ranchToday,
  }) async {
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: EvaluationPreviewPage(
          session: session,
          scope: current,
          authorization: (_, _) => authorization.value,
          authorizationChanges: authorization,
          professionals: roster,
          ranchToday: ranchToday ?? (_) => testRanchToday,
          examples: [
            example(scope, 'Evaluación anterior del animal A'),
            example(otherAnimal, 'Evaluación del animal B'),
            example(otherRanch, 'Evaluación del rancho B'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'worker with health.capture and veterinarian without a current grant cannot register',
    (tester) async {
      authorization.value = EvaluationAccess.historyOnly;
      establish(session, profile: 'WORKER');
      await mount(tester);
      expect(find.text(recordButton), findsNothing);
      expect(
        find.textContaining('Evaluación anterior del animal A'),
        findsOneWidget,
      );
      establish(session);
      await tester.pumpAndSettle();
      expect(find.text(recordButton), findsNothing);
      authorization.value = EvaluationAccess.professionalRegistration;
      await tester.pumpAndSettle();
      expect(find.text(recordButton), findsOneWidget);
      await tapText(tester, recordButton);
      authorization.value = EvaluationAccess.historyOnly;
      await tester.pumpAndSettle();
      expect(field(EvaluationField.protocol), findsNothing);
      expect(find.text(reviewButton), findsNothing);
    },
  );

  testWidgets(
    'validation preserves input and a result is never selected automatically',
    (tester) async {
      await mount(tester);
      await tapText(tester, recordButton);
      await tester.enterText(field(EvaluationField.date), '2026-02-11');
      await tester.enterText(
        field(EvaluationField.observations),
        'Edad y medidas como contexto',
      );
      expect(
        tester
            .widget<DropdownButton<EvaluationResult>>(
              field(EvaluationField.result),
            )
            .value,
        isNull,
      );
      await tapText(tester, reviewButton);
      expect(find.text('Selecciona el resultado profesional.'), findsOneWidget);
      expect(find.text('Edad y medidas como contexto'), findsOneWidget);
      await fill(tester, protocol: ' ');
      await tapText(tester, reviewButton);
      expect(
        find.text('Ingresa una referencia de 1 a 1000 caracteres.'),
        findsOneWidget,
      );
      expect(find.text('Observación nueva'), findsOneWidget);
      expect(find.text('2026-02-11'), findsOneWidget);
      expect(find.text('12:30:00-06:00'), findsOneWidget);
      expect(
        tester
            .widget<DropdownButton<String>>(field(EvaluationField.professional))
            .value,
        professional.id,
      );
      expect(
        tester
            .widget<DropdownButton<EvaluationResult>>(
              field(EvaluationField.result),
            )
            .value,
        EvaluationResult.unfit,
      );
    },
  );

  testWidgets('confirmation revalidates the ranch day and preserves history', (
    tester,
  ) async {
    var ranchToday = '2026-02-11';
    final requestedRanches = <String>[];
    await mount(
      tester,
      ranchToday: (ranchId) {
        requestedRanches.add(ranchId);
        return ranchToday;
      },
    );
    await tapText(tester, recordButton);
    await fill(tester);
    expect(find.text(futureDateError), findsNothing);

    // The host corrects its ranch-day reference while the form remains open.
    ranchToday = '2026-02-10';
    await tapText(tester, reviewButton);
    expect(find.text(futureDateError), findsOneWidget);
    expect(find.text('2026-02-11 · No apta'), findsNothing);
    expect(
      find.textContaining('Evaluación anterior del animal A'),
      findsOneWidget,
    );

    // When the ranch reaches the effective date, retry without editing it.
    ranchToday = '2026-02-11';
    await tapText(tester, reviewButton);
    expect(find.text('2026-02-11 · No apta'), findsOneWidget);
    expect(
      find.textContaining('Evaluación anterior del animal A'),
      findsOneWidget,
    );
    expect(requestedRanches, isNotEmpty);
    expect(requestedRanches.toSet(), {ranchA.id});
  });

  testWidgets(
    'future dates show an error immediately and cannot enter history',
    (tester) async {
      await mount(tester);
      await tapText(tester, recordButton);
      await fill(tester);
      await tester.enterText(field(EvaluationField.date), '2026-02-12');
      await tester.pumpAndSettle();
      expect(find.text(futureDateError), findsOneWidget);
      await tapText(tester, reviewButton);
      expect(find.text(futureDateError), findsOneWidget);
      expect(find.text('2026-02-12 · No apta'), findsNothing);
      expect(
        find.textContaining('Evaluación anterior del animal A'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'review adds a local example while retaining previous evaluations',
    (tester) async {
      await mount(tester);
      await tapText(tester, recordButton);
      await fill(tester);
      await tapText(tester, reviewButton);
      expect(find.text('Historial de prueba'), findsOneWidget);
      expect(
        find.textContaining('Los cambios solo duran en esta vista.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Evaluación anterior del animal A'),
        findsOneWidget,
      );
      expect(find.textContaining('Observación nueva'), findsOneWidget);
      expect(find.text('2026-02-11 · No apta'), findsOneWidget);
    },
  );

  testWidgets(
    'confirmation rechecks revocation before the visible action can change history',
    (tester) async {
      await mount(tester);
      await tapText(tester, recordButton);
      await fill(tester);
      final confirm = find.widgetWithText(OutlinedButton, reviewButton);
      await tester.ensureVisible(confirm);
      final onPressed = tester.widget<OutlinedButton>(confirm).onPressed!;
      expect(find.byType(ListTile), findsOneWidget);

      authorization.value = EvaluationAccess.historyOnly;
      // Invoke the old action before pumping the frame scheduled by the notifier.
      expect(confirm, findsOneWidget);
      onPressed();
      await tester.pumpAndSettle();

      expect(find.byType(ListTile), findsOneWidget);
      expect(
        find.textContaining('Evaluación anterior del animal A'),
        findsOneWidget,
      );
      expect(find.textContaining('Observación nueva'), findsNothing);
      expect(find.text('2026-02-11 · No apta'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'without scoped professionals registration cannot open or confirm',
    (tester) async {
      await mount(tester, roster: const []);
      expect(
        find.text('No hay profesionales autorizados en este ámbito.'),
        findsOneWidget,
      );
      expect(find.text(recordButton), findsNothing);
      expect(find.text(reviewButton), findsNothing);
      expect(find.byType(ListTile), findsOneWidget);
    },
  );

  testWidgets(
    'animal, ranch and account changes cannot show another scope’s data',
    (tester) async {
      await mount(tester);
      await tapText(tester, recordButton);
      await tester.enterText(
        field(EvaluationField.observations),
        'Nota privada A',
      );
      await choose(tester, EvaluationField.professional, professional.name);
      await mount(tester, current: otherAnimal);
      await tapText(tester, recordButton);
      expect(
        tester
            .widget<DropdownButton<String>>(field(EvaluationField.professional))
            .value,
        isNull,
      );
      expect(find.text('Nota privada A'), findsNothing);
      expect(
        find.textContaining('Evaluación anterior del animal A'),
        findsNothing,
      );
      expect(find.textContaining('Evaluación del animal B'), findsOneWidget);

      expect(session.selectRanch(ranchB.id), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Sin acceso a esta evaluación.'), findsOneWidget);
      expect(find.textContaining('Evaluación del animal B'), findsNothing);

      await mount(tester, current: otherRanch);
      await tapText(tester, recordButton);
      final selector = tester.widget<DropdownButton<String>>(
        field(EvaluationField.professional),
      );
      expect(selector.items!.map((item) => item.value), [professionalB.id]);
      expect(selector.value, isNull);
      await choose(tester, EvaluationField.professional, professionalB.name);
      expect(find.textContaining('Evaluación del rancho B'), findsOneWidget);
      expect(
        find.textContaining('Evaluación anterior del animal A'),
        findsNothing,
      );

      establish(
        session,
        identity: const Account(id: 'cuenta-b', name: 'Cuenta ficticia B'),
      );
      expect(session.selectRanch(ranchB.id), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Sin acceso a esta evaluación.'), findsOneWidget);
      expect(find.textContaining('Evaluación del rancho B'), findsNothing);
      expect(find.text(recordButton), findsNothing);
    },
  );
}
