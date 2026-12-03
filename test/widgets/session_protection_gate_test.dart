import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/session/offline_access_policy.dart';
import 'package:ovimobile/session/session_protection_controller.dart';
import 'package:ovimobile/session/session_protection_gate.dart';
import 'package:ovimobile/session/session_protection_ports.dart';

const _identity = (accountId: 'account-a', deviceId: 'device-a');
const _otherIdentity = (accountId: 'account-b', deviceId: 'device-a');
const _permission = (
  ranchId: 'ranch-a',
  section: 'animals',
  capability: OfflineCapability.capture,
);

void main() {
  late _Clock clock;
  late _UnlockProvider provider;
  late SessionProtectionController controller;
  late OfflineAuthorizationMetadata authorization;
  late int contentBuilds;
  late int contentDisposals;

  setUp(() {
    clock = _Clock();
    provider = _UnlockProvider();
    controller = SessionProtectionController(
      clock: clock,
      unlockProvider: provider,
    );
    addTearDown(controller.dispose);
    authorization = _grant();
    contentBuilds = 0;
    contentDisposals = 0;
  });

  Widget app({
    required OfflineAuthorizationMetadata? metadata,
    OfflineIdentity identity = _identity,
    VoidCallback? onReconnect,
    VoidCallback? onRecoverAccount,
    VoidCallback? onSupport,
  }) => MaterialApp(
    home: SessionProtectionGate(
      controller: controller,
      policy: OfflineAccessPolicy(clock),
      identity: identity,
      permission: _permission,
      metadata: metadata,
      onReconnect: onReconnect,
      onRecoverAccount: onRecoverAccount,
      onSupport: onSupport,
      contentBuilder: (_) {
        contentBuilds++;
        return _ProtectedContent(onDispose: () => contentDisposals++);
      },
    ),
  );

  testWidgets('el acceso en línea requiere perfil vigente y desbloqueo local', (
    tester,
  ) async {
    final verification = Completer<bool>();
    var checks = 0;
    final gate = MaterialApp(
      home: SessionProtectionGate.online(
        controller: controller,
        policy: OfflineAccessPolicy(clock),
        identity: _identity,
        serverUnavailable: false,
        verifyOnline: () async =>
            ++checks == 1 ? await verification.future : false,
        contentBuilder: (_) => const Text('Sanidad en línea'),
      ),
    );
    await tester.pumpWidget(gate);
    expect(find.text('Desbloquear'), findsNothing);
    verification.complete(true);
    await tester.pump();
    expect(find.text('Sanidad en línea'), findsNothing);
    await tester.tap(find.text('Desbloquear'));
    await tester.pump();
    expect(find.text('Sanidad en línea'), findsOneWidget);
    clock.elapsed = const Duration(minutes: 1);
    await tester.pump(clock.elapsed);
    await tester.pump();
    expect(find.text('Sanidad en línea', skipOffstage: false), findsNothing);
    expect(controller.isLocked, isTrue);
    expect(find.text('Reconectar'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'al volver del selector Android conserva el formulario oculto hasta revalidar y desbloquear',
    (tester) async {
      final revalidation = Completer<bool>();
      var checks = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: SessionProtectionGate.online(
            controller: controller,
            policy: OfflineAccessPolicy(clock),
            identity: _identity,
            serverUnavailable: false,
            verifyOnline: () async =>
                ++checks == 1 || await revalidation.future,
            contentBuilder: (_) => const Scaffold(body: TextField()),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Desbloquear'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'observación previa');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(find.text('observación previa'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('observación previa'), findsNothing);
      expect(find.text('Desbloquear'), findsNothing);
      revalidation.complete(true);
      await tester.pump();
      expect(find.text('observación previa'), findsNothing);
      await tester.tap(find.text('Desbloquear'));
      await tester.pump();
      expect(find.text('observación previa'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.lock();
    },
  );

  testWidgets(
    'waits for initial unlock and retains hidden content on later locks',
    (tester) async {
      await tester.pumpWidget(app(metadata: authorization));
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.text('Contenido protegido'), findsNothing);
      expect(contentBuilds, 0);

      await tester.tap(find.text('Desbloquear'));
      await tester.pumpAndSettle();
      expect(find.text('Contenido protegido'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.text('Contenido protegido'), findsNothing);
      expect(contentDisposals, 0);
      expect(
        find.text('Contenido protegido', skipOffstage: false),
        findsOneWidget,
      );
      final buildsWhilePaused = contentBuilds;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock.elapsed = const Duration(minutes: 5);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.text('Contenido protegido'), findsNothing);
      expect(contentBuilds, buildsWhilePaused);
    },
  );

  testWidgets('expiry removes content and only exposes configured assistance', (
    tester,
  ) async {
    const beforeExpiry = Duration(days: 7, milliseconds: -1);
    clock.elapsed = beforeExpiry;
    var reconnects = 0;
    var recoveries = 0;
    var supportRequests = 0;
    await tester.pumpWidget(
      app(
        metadata: authorization,
        onReconnect: () => reconnects++,
        onRecoverAccount: () => recoveries++,
      ),
    );
    await tester.tap(find.text('Desbloquear'));
    await tester.pump();
    expect(find.text('Contenido protegido'), findsOneWidget);

    clock.elapsed = const Duration(days: 7);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Autorización offline vencida'), findsOneWidget);
    expect(find.text('Contenido protegido'), findsNothing);
    expect(find.text('Desbloquear'), findsNothing);
    expect(find.text('Soporte'), findsNothing);
    await tester.tap(find.text('Reconectar'));
    await tester.tap(find.text('Recuperar cuenta'));
    expect(reconnects, 1);
    expect(recoveries, 1);

    await tester.pumpWidget(
      app(metadata: authorization, onSupport: () => supportRequests++),
    );
    await tester.tap(find.text('Soporte'));
    expect(supportRequests, 1);
    expect(find.text('Reconectar'), findsNothing);
    expect(find.text('Recuperar cuenta'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.lock();
  });

  testWidgets(
    'missing metadata or an unavailable provider cannot expose content',
    (tester) async {
      await tester.pumpWidget(app(metadata: null));
      expect(find.text('Acceso offline no disponible'), findsOneWidget);
      expect(find.text('Desbloquear'), findsNothing);
      provider.isAvailable = false;
      await tester.pumpWidget(app(metadata: authorization));
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(
        find.textContaining('desbloqueo de pantalla compatible'),
        findsOneWidget,
      );
      expect(find.text('Desbloquear'), findsNothing);
      expect(contentBuilds, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an account switch rejects pending unlocks and old button callbacks',
    (tester) async {
      provider.pending = Completer<LocalUnlockResult>();
      await tester.pumpWidget(app(metadata: authorization));
      final unlock = find.widgetWithText(FilledButton, 'Desbloquear');
      final oldCallback = tester.widget<FilledButton>(unlock).onPressed!;
      await tester.tap(unlock);
      await tester.pump();
      expect(provider.calls, 1);

      await tester.pumpWidget(
        app(
          metadata: _grant(identity: _otherIdentity),
          identity: _otherIdentity,
        ),
      );
      provider.pending!.complete(LocalUnlockResult.unlocked);
      await tester.pumpAndSettle();
      oldCallback();
      expect(provider.calls, 1);
      expect(controller.isLocked, isTrue);
      expect(contentBuilds, 0);

      provider.pending = null;
      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(find.text('Contenido protegido'), findsOneWidget);
      controller.lock();
      await tester.pumpAndSettle();
    },
  );

  for (final reason in ['expired', 'revoked', 'unverifiable']) {
    testWidgets('late local success cannot bypass $reason offline access', (
      tester,
    ) async {
      final pending = Completer<LocalUnlockResult>();
      provider.pending = pending;
      await tester.pumpWidget(app(metadata: authorization));
      await tester.tap(find.text('Desbloquear'));
      // Complete before an expiry timer or a widget rebuild can process the
      // change. The completion must validate the current policy itself.
      switch (reason) {
        case 'expired':
          clock.elapsed = const Duration(days: 7);
        case 'revoked':
          await tester.pumpWidget(app(metadata: _grant(revoked: true)));
        case 'unverifiable':
          clock.continuityId = 'new boot';
      }
      pending.complete(LocalUnlockResult.unlocked);
      await tester.pumpAndSettle();
      expect(controller.isLocked, isTrue);
      expect(contentBuilds, 0);
      expect(find.text('Desbloquear'), findsNothing);
      expect(
        find.text(
          reason == 'expired'
              ? 'Autorización offline vencida'
              : 'Acceso offline no disponible',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'revocation unmounts content and a valid grant requires a fresh unlock',
    (tester) async {
      await tester.pumpWidget(app(metadata: authorization));
      await tester.tap(find.text('Desbloquear'));
      await tester.pumpAndSettle();
      expect(find.text('Contenido protegido'), findsOneWidget);
      await tester.pumpWidget(app(metadata: _grant(revoked: true)));
      expect(contentDisposals, 1);
      expect(
        find.text('Contenido protegido', skipOffstage: false),
        findsNothing,
      );
      await tester.pumpWidget(app(metadata: _grant()));
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.text('Contenido protegido'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an unmounted gate rejects its pending result and old callback', (
    tester,
  ) async {
    final pending = Completer<LocalUnlockResult>();
    provider.pending = pending;
    await tester.pumpWidget(app(metadata: authorization));
    final unlock = find.widgetWithText(FilledButton, 'Desbloquear');
    final oldCallback = tester.widget<FilledButton>(unlock).onPressed!;
    await tester.tap(unlock);
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(LocalUnlockResult.unlocked);
    await tester.pumpAndSettle();
    oldCallback();
    expect(provider.calls, 1);
    expect(controller.isLocked, isTrue);
    expect(tester.takeException(), isNull);
  });
}

OfflineAuthorizationMetadata _grant({
  OfflineIdentity identity = _identity,
  bool revoked = false,
}) {
  final reference = DateTime.utc(2026, 11, 19);
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: 'test-grant',
      identity: identity,
      serverReferenceAt: reference,
      expiresAt: reference.add(const Duration(days: 7)),
      permissions: {_permission},
      revoked: revoked,
    ),
    referenceReading: const MonotonicReading(Duration.zero, 'boot'),
  );
}

class _ProtectedContent extends StatefulWidget {
  const _ProtectedContent({required this.onDispose});

  final VoidCallback onDispose;

  @override
  State<_ProtectedContent> createState() => _ProtectedContentState();
}

class _ProtectedContentState extends State<_ProtectedContent> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Text('Contenido protegido'));
}

class _Clock implements MonotonicClock {
  Duration elapsed = Duration.zero;
  String continuityId = 'boot';

  @override
  MonotonicReading read() => MonotonicReading(elapsed, continuityId);
}

class _UnlockProvider implements LocalUnlockProvider {
  @override
  bool isAvailable = true;
  int calls = 0;
  Completer<LocalUnlockResult>? pending;

  @override
  Future<LocalUnlockResult> unlock() async {
    calls++;
    return pending?.future ?? LocalUnlockResult.unlocked;
  }
}
