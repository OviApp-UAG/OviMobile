// Avisos de reloj y de retiro de acceso dentro de la aplicación, y
// comprobación de que un retiro deja de mostrar el área operativa.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/auth/auth_page.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/navigation/app_shell.dart';
import 'package:ovimobile/offline_trust/offline_trust_controller.dart';
import 'package:ovimobile/offline_trust/offline_trust_frame.dart';
import 'package:ovimobile/offline_trust/revocation_records.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';

import '../support/fixtures.dart';
import '../widgets/layout_accessibility_test.dart'
    show expectAccessibilityGuidelines, setPhoneSurface;
import 'support.dart';

/// Referencia de la autorización de `testSessionNavigation`.
final _fixtureReference = DateTime.utc(2026, 11, 19);

void main() {
  late SessionController session;
  late MemoryRevocationStore records;
  late FakeWallClock wall;

  setUp(() {
    session = SessionController();
    records = MemoryRevocationStore();
    wall = FakeWallClock(_fixtureReference);
    addTearDown(session.dispose);
  });

  void establish({List<String>? only}) => session.establish(
    account: fakeAccount,
    memberships: [
      for (final ranch in [ranchOne, ranchTwo])
        if (only == null || only.contains(ranch.id)) membership(ranch),
    ],
    activeRanchId: ranchOne.id,
  );

  Future<void> pumpApp(
    WidgetTester tester, {
    bool requireSignIn = false,
    bool active = true,
  }) async {
    await tester.pumpWidget(
      OviApp(
        requireSignIn: requireSignIn,
        apiConfig: const ApiNotConfigured(),
        sessionController: session,
        // La base de la cuenta no se abre en pruebas de widgets.
        openLocalStore: failingLocalStore(const OpenFailed()),
        sessionNavigation: testSessionNavigation(session),
        offlineTrust: active
            ? OfflineTrustDependencies(records: records, wallClock: wall.call)
            : null,
      ),
    );
    await tester.pumpAndSettle();
  }

  OfflineTrustController trustOf(WidgetTester tester) =>
      OfflineTrustScope.of(tester.element(find.byType(AppShell)));

  testWidgets('sin avisos, la aplicación se ve igual', (tester) async {
    establish();
    await pumpApp(tester);
    await unlockTestSession(tester);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.textContaining('fecha y hora'), findsNothing);
    expect(find.textContaining('retir'), findsNothing);
    expect(trustOf(tester).isActive, isTrue);
  });

  testWidgets('con el módulo sin activar no se muestra ningún aviso', (
    tester,
  ) async {
    establish();
    wall.advance(const Duration(days: 30));
    await pumpApp(tester, active: false);
    await unlockTestSession(tester);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.textContaining('fecha y hora'), findsNothing);
    expect(trustOf(tester).isActive, isFalse);
  });

  testWidgets('reloj adelantado más de 5 minutos: advertencia visible sin '
      'impedir la captura', (tester) async {
    establish();
    wall.advance(const Duration(minutes: 6));
    await pumpApp(tester);
    await unlockTestSession(tester);

    expect(find.text('Revisa la fecha y hora del teléfono'), findsOneWidget);
    expect(find.textContaining('van adelantadas'), findsOneWidget);
    expect(find.textContaining('marcada como no verificable'), findsOneWidget);
    // El área operativa sigue disponible.
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text('Inicio').hitTestable(), findsOneWidget);
  });

  testWidgets('reloj atrasado: la advertencia lo dice y desaparece al '
      'corregirlo', (tester) async {
    establish();
    wall.advance(const Duration(hours: -2));
    await pumpApp(tester);
    await unlockTestSession(tester);
    expect(find.textContaining('van atrasadas'), findsOneWidget);

    // La persona corrige la hora en los ajustes y vuelve a la aplicación.
    wall.now = _fixtureReference;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Revisa la fecha y hora del teléfono'), findsNothing);
    expect(find.byType(AppShell), findsOneWidget);
  });

  testWidgets('al salir de la aplicación los avisos quedan detrás del '
      'bloqueo', (tester) async {
    establish();
    wall.advance(const Duration(minutes: 6));
    await pumpApp(tester);
    await unlockTestSession(tester);
    final notice = find.text('Revisa la fecha y hora del teléfono');
    expect(notice.hitTestable(), findsOneWidget);

    // «inactive»: en «paused» el motor de pruebas ya no dibuja cuadros.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(notice, findsNothing);
    expect(notice.hitTestable(), findsNothing);
    expect(find.text('Sesión bloqueada'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  });

  testWidgets('dentro de la tolerancia no hay advertencia', (tester) async {
    establish();
    wall.advance(const Duration(minutes: 5));
    await pumpApp(tester);
    await unlockTestSession(tester);
    expect(find.text('Revisa la fecha y hora del teléfono'), findsNothing);
  });

  testWidgets('sesión revocada: se deja de mostrar el área operativa y el '
      'acceso informa que lo pendiente se conserva', (tester) async {
    establish();
    await pumpApp(tester, requireSignIn: true);
    await unlockTestSession(tester);
    expect(find.byType(AppShell), findsOneWidget);

    unawaited(
      trustOf(tester).reportRevocation(
        AccessRevocation(
          kind: RevocationKind.session,
          accountId: fakeAccount.id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Bloqueado por la protección de sesión: nada del rancho en pantalla.
    expect(find.byType(AppShell), findsNothing);
    expect(find.text(ranchOne.name), findsNothing);
    expect(find.text('Acceso offline no disponible'), findsOneWidget);
    expect(find.text('Desbloquear'), findsNothing);

    // El inicio de sesión retira la cuenta revocada.
    session.clear();
    await tester.pumpAndSettle();
    expect(find.byType(AuthPage), findsOneWidget);
    expect(find.text('Acceso retirado en este teléfono'), findsOneWidget);
    expect(
      find.textContaining('sigue guardado y cifrado en este teléfono'),
      findsOneWidget,
    );
    expect(find.textContaining('otra cuenta no puede verlo'), findsOneWidget);
    expect(
      RevocationLedger.decode(records.entries[fakeAccount.id]).hold,
      isNotNull,
    );
  });

  testWidgets('permiso retirado en un rancho: bloquea de inmediato y, con la '
      'autorización siguiente, avisa sin datos del rancho', (tester) async {
    establish();
    await pumpApp(tester);
    await unlockTestSession(tester);

    unawaited(
      trustOf(tester).reportRevocation(
        AccessRevocation(
          kind: RevocationKind.permission,
          accountId: fakeAccount.id,
          ranchIds: {ranchTwo.id},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppShell), findsNothing);
    expect(find.text('Acceso offline no disponible'), findsOneWidget);

    // Se vuelve a abrir la aplicación; el servidor ya solo entrega un rancho.
    await tester.pumpWidget(const SizedBox());
    establish(only: [ranchOne.id]);
    await pumpApp(tester);
    await unlockTestSession(tester);

    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text('Acceso a rancho retirado'), findsOneWidget);
    expect(
      find.textContaining('Se retiró tu acceso a un rancho'),
      findsOneWidget,
    );
    expect(
      find.textContaining('no se puede consultar ni editar'),
      findsOneWidget,
    );
    expect(find.textContaining(ranchTwo.name), findsNothing);
    // Sin entrega disponible (MOB-020) no se ofrece el botón.
    expect(find.text('Entregar ahora'), findsNothing);
  });

  for (final scale in const [1.0, 2.0]) {
    testWidgets('360×640 con escala $scale: los avisos no desbordan y dejan '
        'usar la aplicación', (tester) async {
      setPhoneSurface(tester, scale);
      records.entries[fakeAccount.id] = RevocationLedger(
        records: [
          RevocationRecord(
            ranchId: ranchTwo.id,
            detectedAt: _fixtureReference,
            awaitingReceipt: 3,
          ),
          RevocationRecord(
            ranchId: 'rancho-ficticio-9',
            detectedAt: _fixtureReference,
            stage: RevocationStage.purged,
            awaitingReceipt: 0,
            retainedOperations: 2,
          ),
        ],
      ).encode();
      establish(only: [ranchOne.id]);
      wall.advance(const Duration(minutes: 30));
      await pumpApp(tester);
      await unlockTestSession(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Revisa la fecha y hora del teléfono'), findsOneWidget);
      expect(find.textContaining('3 capturas anteriores'), findsOneWidget);
      await expectAccessibilityGuidelines(tester);

      // Los avisos se desplazan dentro de su propia franja.
      final notices = find
          .ancestor(
            of: find.text('Revisa la fecha y hora del teléfono'),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Entendido'),
        60,
        scrollable: notices,
      );
      expect(
        find.textContaining('2 capturas quedaron en revisión'),
        findsOneWidget,
      );
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.text('Capturas anteriores recibidas'), findsNothing);
      expect(
        RevocationLedger.decode(records.entries[fakeAccount.id])
            .records['rancho-ficticio-9']!
            .acknowledged,
        isTrue,
      );

      // La navegación inferior sigue alcanzable debajo de los avisos.
      expect(find.text('Cuenta y rancho').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  group('textos de los avisos', () {
    RevocationRecord record(int? awaiting, {int retained = 0}) =>
        RevocationRecord(
          ranchId: 'rancho-ficticio-1',
          detectedAt: _fixtureReference,
          awaitingReceipt: awaiting,
          retainedOperations: retained,
        );

    test('cuentan lo pendiente sin nombrar el rancho', () {
      expect(
        pendingRevocationMessage([record(1)]),
        contains('Una captura anterior al retiro sigue guardada y cifrada'),
      );
      expect(
        pendingRevocationMessage([record(2), record(3)]),
        allOf(
          contains('2 ranchos'),
          contains('5 capturas anteriores al retiro siguen guardadas'),
        ),
      );
      expect(
        pendingRevocationMessage([record(null)]),
        contains(
          'Lo que capturaste antes del retiro y aún no se envía sigue '
          'guardado y cifrado',
        ),
      );
    });

    test('dicen qué quedó en revisión tras el acuse', () {
      expect(
        settledRevocationMessage([record(0)]),
        isNot(contains('revisión')),
      );
      expect(
        settledRevocationMessage([record(0, retained: 1)]),
        contains('Una captura quedó en revisión del servidor'),
      );
    });

    test('distinguen sesión, dispositivo y suspensión', () {
      AccessHold hold(RevocationKind kind) =>
          AccessHold(kind: kind, detectedAt: _fixtureReference, ranchIds: []);
      expect(
        accessHoldMessage(hold(RevocationKind.session)),
        contains('fue cerrada desde el servidor'),
      );
      expect(
        accessHoldMessage(hold(RevocationKind.device)),
        contains('dejó de estar autorizado'),
      );
      expect(
        accessHoldMessage(hold(RevocationKind.accountSuspended)),
        contains('soporte'),
      );
      for (final kind in [
        RevocationKind.session,
        RevocationKind.device,
        RevocationKind.accountSuspended,
      ]) {
        expect(accessHoldMessage(hold(kind)), contains('no se borró'));
      }
    });
  });
}
