import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/births/protected_birth_entry.dart';
import 'package:ovimobile/navigation/destinations.dart';
import 'package:ovimobile/pages/home_page.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';

import '../support/fixtures.dart';
import '../support/storage_fakes.dart';

const _accountB = Account(id: 'account-b', name: 'Cuenta B');
const _consult = (
  ranchId: 'rancho-ficticio-1',
  section: 'animals',
  capability: OfflineCapability.consult,
);
const _capture = (
  ranchId: 'rancho-ficticio-1',
  section: 'animals',
  capability: OfflineCapability.capture,
);
const _anotherSection = (
  ranchId: 'rancho-ficticio-1',
  section: 'finance',
  capability: OfflineCapability.consult,
);

void main() {
  late SessionController session;
  late _Clock clock;
  late _Unlock unlock;

  setUp(() {
    session = SessionController();
    clock = _Clock();
    unlock = _Unlock();
    addTearDown(session.dispose);
  });

  void establish([Account account = fakeAccount]) => session.establish(
    account: account,
    memberships: [membership(ranchOne), membership(ranchTwo)],
    activeRanchId: ranchOne.id,
  );

  Widget app({
    Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity)? read,
    Widget? actions,
    bool configureProtection = true,
    LocalStoreOpenFn? openLocalStore,
    Future<bool> Function(ActiveSession)? verifyOnlineProfile,
  }) => OviApp(
    apiConfig: const ApiNotConfigured(),
    sessionController: session,
    verifyOnlineProfile: verifyOnlineProfile,
    openLocalStore: openLocalStore ?? neverOpensLocalStore,
    destinations: actions == null
        ? null
        : [
            AppDestination(
              label: 'Inicio',
              icon: Icons.home_outlined,
              selectedIcon: Icons.home,
              builder: (_) => Center(child: actions),
            ),
            ...appDestinations.skip(1),
          ],
    sessionNavigation: configureProtection
        ? SessionNavigationDependencies(
            deviceId: 'test-device',
            clock: clock,
            unlockProvider: unlock,
            membershipAllows: (membership, _) =>
                membership.permissions.contains('PERMISO_PRUEBA_A'),
            readAuthorization: read ?? ((identity) async => _grant(identity)),
          )
        : null,
  );

  testWidgets('authorized birth entry opens the protected persistent editor', (
    tester,
  ) async {
    final phone = (await tester.runAsync(FakePhone.create))!;
    addTearDown(phone.dispose);
    final opened = (await tester.runAsync(
      () => phone.factory().open(fakeAccount.id),
    ))!;
    session.establish(
      account: fakeAccount,
      memberships: [
        membership(
          ranchOne,
          permissions: {'PERMISO_PRUEBA_A', 'reproduction.capture'},
        ),
      ],
    );
    await tester.pumpWidget(
      app(
        actions: const ProtectedBirthEntry(
          mothers: [],
          pregnancies: [],
          breeds: {},
          colors: {},
        ),
        openLocalStore: (_) async => opened,
        read: (identity) async => _grant(
          identity,
          permissions: {
            for (final capability in OfflineCapability.values)
              (
                ranchId: ranchOne.id,
                section: 'reproduction',
                capability: capability,
              ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    final entry = find.widgetWithText(FilledButton, 'Borradores de parto');
    expect(tester.widget<FilledButton>(entry).onPressed, isNotNull);
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Nuevo borrador'), findsOneWidget);
    expect(find.text('Generar fichas'), findsNothing);
    // El centro de conflictos lee la cola SQLite real al abrir el almacén;
    // esa E/S termina fuera del reloj simulado y debe drenarse antes de cerrar.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'el perfil sanitario en línea llega a inicio sin abrir la base local',
    (tester) async {
      session.establish(
        account: fakeAccount,
        memberships: [
          membership(
            ranchOne,
            profile: 'PRIVATE_VETERINARIAN',
            permissions: {'health.read'},
          ),
        ],
      );
      var grantReads = 0;
      var dbOpens = 0;
      await tester.pumpWidget(
        app(
          actions: const Text('Operación sanitaria'),
          verifyOnlineProfile: (expected) async =>
              identical(expected, session.state),
          read: (_) async {
            grantReads++;
            return null;
          },
          openLocalStore: (id) {
            dbOpens++;
            return neverOpensLocalStore(id);
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      expect(find.text('Operación sanitaria'), findsOneWidget);
      expect(grantReads, 0);
      expect(dbOpens, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('sign-in is available and a session alone stays blocked', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      app(
        configureProtection: false,
        openLocalStore: (id) {
          opens++;
          return neverOpensLocalStore(id);
        },
      ),
    );
    expect(find.text('Inicio de sesión'), findsOneWidget);
    establish();
    await tester.pumpAndSettle();
    expect(find.text('Acceso offline no disponible'), findsOneWidget);
    expect(find.textContaining(fakeAccount.name), findsNothing);
    expect(find.text(welcomeText), findsNothing);
    expect(opens, 0);
    session.clear();
    await tester.pumpAndSettle();
    expect(find.text('Inicio de sesión'), findsOneWidget);
  });

  testWidgets(
    'the real coordinator withdraws storage access at offline expiry',
    (tester) async {
      establish();
      clock.elapsed = const Duration(days: 7) - const Duration(milliseconds: 1);
      var opens = 0;
      await tester.pumpWidget(
        app(
          openLocalStore: (id) {
            opens++;
            return neverOpensLocalStore(id);
          },
        ),
      );
      await tester.pump();
      expect(opens, 0);
      await tester.tap(find.text('Desbloquear'));
      await tester.pump();
      final storage = LocalStoreScope.of(
        tester.element(find.text(welcomeText)),
      );
      expect(opens, 1);
      expect(storage.state, isA<LocalStoreOpening>());

      clock.elapsed = const Duration(days: 7);
      expect(storage.state, isA<LocalStoreClosed>());
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Autorización offline vencida'), findsOneWidget);
      expect(storage.state, isA<LocalStoreClosed>());
      expect(opens, 1);
    },
  );

  testWidgets(
    'switching accounts during local unlock discards the old result',
    (tester) async {
      establish();
      final pending = Completer<LocalUnlockResult>();
      unlock.pending = pending.future;
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desbloquear'));
      await tester.pump();
      establish(_accountB);
      await tester.pump();
      await tester.pump();
      pending.complete(LocalUnlockResult.unlocked);
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.textContaining(_accountB.name), findsNothing);
      expect(find.textContaining(fakeAccount.name), findsNothing);
      unlock.pending = null;
      await unlockTestSession(tester);
      expect(find.text('Cuenta: Cuenta B'), findsOneWidget);
    },
  );

  testWidgets(
    'an obsolete authorization read cannot replace the active account grant',
    (tester) async {
      establish();
      final older = Completer<OfflineAuthorizationMetadata?>();
      await tester.pumpWidget(
        app(
          read: (identity) => identity.accountId == fakeAccount.id
              ? older.future
              : Future.value(_grant(identity)),
        ),
      );
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      establish(_accountB);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      older.complete(
        _grant((accountId: fakeAccount.id, deviceId: 'test-device')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cuenta: Cuenta B'), findsOneWidget);
      expect(find.textContaining(fakeAccount.name), findsNothing);
    },
  );

  testWidgets(
    'ranch and session permission changes deny stale content and preserve selection',
    (tester) async {
      establish();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      expect(find.text('Rancho activo: Rancho Ficticio Uno'), findsOneWidget);
      expect(session.selectRanch(ranchTwo.id), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.textContaining(ranchOne.name), findsNothing);
      expect((session.state as ActiveSession).activeRanch, ranchTwo);
      expect(session.selectRanch(ranchOne.id), isTrue);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      session.establish(
        account: fakeAccount,
        memberships: [membership(ranchOne, permissions: const {})],
      );
      await tester.pumpAndSettle();
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect((session.state as ActiveSession).activeRanch, ranchOne);
    },
  );

  testWidgets('consultation does not authorize capture or other sections', (
    tester,
  ) async {
    establish();
    final checked = <bool>[];
    await tester.pumpWidget(
      app(
        actions: Builder(
          builder: (context) {
            return TextButton(
              onPressed: () => checked.addAll([
                for (final permission in [_consult, _capture, _anotherSection])
                  SessionNavigationScope.allows(context, permission),
              ]),
              child: const Text('Comprobar permisos'),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    await tester.tap(find.text('Comprobar permisos'));
    expect(checked, [true, false, false]);
  });

  for (final transition in [
    'same session',
    'account',
    'ranch',
    'new session',
  ]) {
    testWidgets('protected form across $transition', (tester) async {
      establish();
      BuildContext? formContext;
      var executions = 0;
      void runProtectedAction() {
        if (SessionNavigationScope.allows(formContext!, _consult)) executions++;
      }

      await tester.pumpWidget(
        app(
          read: (identity) async => _grant(
            identity,
            permissions: {
              _consult,
              (
                ranchId: ranchTwo.id,
                section: 'animals',
                capability: OfflineCapability.consult,
              ),
            },
          ),
          actions: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (context) {
                    formContext = context;
                    return _TestForm(onExecute: runProtectedAction);
                  },
                ),
              ),
              child: const Text('Abrir formulario'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await tester.tap(find.text('Abrir formulario'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.enterText(find.byType(TextField), 'BORRADOR-A');
      await tester.pump();
      final original = formContext!;
      final actionPosition = tester.getCenter(find.text('Ejecutar consulta'));
      expect(find.bySemanticsLabel('Ejecutar consulta'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
      runProtectedAction();
      expect(executions, 1);

      final gesture = await tester.startGesture(actionPosition);
      clock.elapsed = const Duration(minutes: 5);
      await tester.pump(const Duration(minutes: 5));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(original.mounted, isTrue);
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.text('BORRADOR-A'), findsNothing);
      expect(find.bySemanticsLabel('Ejecutar consulta'), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      final field = tester.widget<EditableText>(
        find.byType(EditableText, skipOffstage: false),
      );
      expect(field.focusNode.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.tapAt(actionPosition);
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(original.mounted, isTrue);
      expect(field.focusNode.hasFocus, isFalse);
      runProtectedAction();
      expect(executions, 1);

      if (transition == 'same session') {
        await unlockTestSession(tester);
        expect(find.text('BORRADOR-A'), findsOneWidget);
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
        await tester.tap(find.text('Ejecutar consulta'));
        expect(executions, 2);
        return;
      }

      switch (transition) {
        case 'account':
          establish(_accountB);
        case 'ranch':
          expect(session.selectRanch(ranchTwo.id), isTrue);
        case 'new session':
          establish();
      }
      await tester.pumpAndSettle();
      expect(original.mounted, isFalse);
      await unlockTestSession(tester);
      if (transition == 'ranch') {
        expect(find.text('Rancho activo: Rancho Ficticio Dos'), findsOneWidget);
      }
      expect(find.text('Abrir formulario'), findsOneWidget);
      expect(find.text('BORRADOR-A', skipOffstage: false), findsNothing);
      await tester.tap(find.text('Abrir formulario'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    });
  }

  testWidgets(
    'temporary lock hides the protected route and dialog and blocks platform back',
    (tester) async {
      establish();
      BuildContext? routeContext;
      BuildContext? dialogContext;
      await tester.pumpWidget(
        app(
          actions: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () {
                  if (!SessionNavigationScope.allows(context, _consult)) return;
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (context) {
                        routeContext = context;
                        return Scaffold(
                          body: TextButton(
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (context) {
                                dialogContext = context;
                                return const AlertDialog(
                                  title: Text('Diálogo protegido'),
                                );
                              },
                            ),
                            child: const Text('Abrir diálogo'),
                          ),
                        );
                      },
                    ),
                  );
                },
                child: const Text('Abrir consulta'),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await tester.tap(find.text('Abrir consulta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir diálogo'));
      await tester.pumpAndSettle();
      expect(find.text('Diálogo protegido'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(routeContext!.mounted, isTrue);
      expect(dialogContext!.mounted, isTrue);
      expect(find.text('Diálogo protegido'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock.elapsed = const Duration(minutes: 5);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.text('Diálogo protegido'), findsNothing);
      expect(SessionNavigationScope.allows(routeContext!, _consult), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dialogContext!.mounted, isTrue);
      await unlockTestSession(tester);
      expect(find.text('Diálogo protegido'), findsOneWidget);
      expect(SessionNavigationScope.allows(routeContext!, _consult), isTrue);
    },
  );
}

class _TestForm extends StatefulWidget {
  const _TestForm({required this.onExecute});

  final VoidCallback onExecute;

  @override
  State<_TestForm> createState() => _TestFormState();
}

class _TestFormState extends State<_TestForm> {
  bool _selected = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        const TextField(),
        Checkbox(
          value: _selected,
          onChanged: (value) => setState(() => _selected = value!),
        ),
        const Spacer(),
        TextButton(
          onPressed: widget.onExecute,
          child: const Text('Ejecutar consulta'),
        ),
      ],
    ),
  );
}

OfflineAuthorizationMetadata _grant(
  OfflineIdentity identity, {
  Set<OfflinePermission> permissions = const {_consult},
}) {
  final reference = DateTime.utc(2026, 11, 19);
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: 'test-grant',
      identity: identity,
      serverReferenceAt: reference,
      expiresAt: reference.add(const Duration(days: 7)),
      permissions: permissions,
    ),
    referenceReading: const MonotonicReading(Duration.zero, 'test'),
  );
}

class _Clock implements MonotonicClock {
  Duration elapsed = Duration.zero;

  @override
  MonotonicReading read() => MonotonicReading(elapsed, 'test');
}

class _Unlock implements LocalUnlockProvider {
  Future<LocalUnlockResult>? pending;

  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async =>
      pending ?? LocalUnlockResult.unlocked;
}
