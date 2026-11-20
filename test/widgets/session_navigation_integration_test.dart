import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/pages/home_page.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';

import '../support/fixtures.dart';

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
  }) => OviApp(
    apiConfig: const ApiNotConfigured(),
    sessionController: session,
    openLocalStore: openLocalStore ?? neverOpensLocalStore,
    welcomeActions: actions,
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

  testWidgets(
    'public welcome remains available and a session alone stays blocked',
    (tester) async {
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
      expect(find.text(welcomeText), findsOneWidget);
      establish();
      await tester.pumpAndSettle();
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.textContaining(fakeAccount.name), findsNothing);
      expect(find.text(welcomeText), findsNothing);
      expect(opens, 0);
      session.clear();
      await tester.pumpAndSettle();
      expect(find.text(welcomeText), findsOneWidget);
    },
  );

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

  testWidgets(
    'background inactivity disposes the protected route and root dialog',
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
      expect(routeContext!.mounted, isFalse);
      expect(dialogContext!.mounted, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock.elapsed = const Duration(minutes: 5);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.text('Diálogo protegido', skipOffstage: false), findsNothing);
      expect(SessionNavigationScope.allows(routeContext!, _consult), isFalse);
      await unlockTestSession(tester);
      expect(find.text('Abrir consulta'), findsOneWidget);
      expect(find.text('Abrir diálogo', skipOffstage: false), findsNothing);
    },
  );
}

OfflineAuthorizationMetadata _grant(OfflineIdentity identity) {
  final reference = DateTime.utc(2026, 11, 19);
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: 'test-grant',
      identity: identity,
      serverReferenceAt: reference,
      expiresAt: reference.add(const Duration(days: 7)),
      permissions: {_consult},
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
