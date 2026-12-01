// Cierre y cambio de sesión en pantalla (MOB-022): qué se avisa antes de
// cerrar, qué se muestra después y qué no puede verse de la cuenta anterior.
// Reglas de negocio 2.5 y 4.3, ADR-004 y escenario A-22.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/session_exit/session_exit_controller.dart';
import 'package:ovimobile/session_exit/session_exit_ports.dart';
import 'package:ovimobile/session_exit/session_exit_records.dart';
import 'package:ovimobile/session_exit/session_exit_texts.dart';

import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';
import '../support/session_exit_fakes.dart';

const _accountB = Account(
  id: 'cuenta-ficticia-b',
  name: 'Otra Cuenta de Prueba',
);
const _token = 'renovacion-ficticia-1';

final class _Clock implements MonotonicClock {
  Duration elapsed = Duration.zero;

  @override
  MonotonicReading read() => MonotonicReading(elapsed, 'prueba');
}

final class _Unlock implements LocalUnlockProvider {
  const _Unlock();

  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}

void main() {
  late SessionController session;
  late MemoryExitStore store;
  late FakeCredentials credentials;
  late FakeRevoker revoker;
  late FakeParticipant participant;

  setUp(() {
    session = SessionController();
    store = MemoryExitStore();
    credentials = FakeCredentials({
      fakeAccount.id: _token,
      _accountB.id: 'renovacion-ficticia-b',
    });
    revoker = FakeRevoker();
    participant = FakeParticipant();
    addTearDown(session.dispose);
  });

  void establish([Account account = fakeAccount]) => session.establish(
    account: account,
    memberships: [membership(ranchOne)],
    activeRanchId: ranchOne.id,
  );

  SessionNavigationDependencies navigationWith({
    MonotonicClock? clock,
    LocalUnlockProvider? unlock = const _Unlock(),
  }) {
    final reading = (clock ?? _Clock()).read()!;
    return SessionNavigationDependencies(
      deviceId: 'dispositivo-ficticio-1',
      clock: clock ?? _Clock(),
      unlockProvider: unlock,
      membershipAllows: (_, _) => true,
      readAuthorization: (identity) async {
        final reference = DateTime.utc(2026, 12, 1);
        return OfflineAuthorizationMetadata(
          authorization: OfflineAuthorization(
            id: 'autorizacion-ficticia-1',
            identity: identity,
            serverReferenceAt: reference,
            expiresAt: reference.add(const Duration(days: 7)),
            permissions: {
              (
                ranchId: ranchOne.id,
                section: 'animals',
                capability: OfflineCapability.consult,
              ),
            },
          ),
          referenceReading: reading,
        );
      },
    );
  }

  Widget app({
    SessionNavigationDependencies? navigation,
    bool protection = true,
  }) => OviApp(
    apiConfig: const ApiNotConfigured(),
    sessionController: session,
    openLocalStore: neverOpensLocalStore,
    // Sin plugins nativos en las pruebas de widgets.
    pendingIntentStore: MemoryPendingIntentStore(),
    sessionNavigation: protection ? navigation ?? navigationWith() : null,
    sessionExit: SessionExitDependencies(
      credentials: credentials,
      revoker: revoker,
      store: store,
      participants: [participant],
    ),
  );

  /// Pantalla alta: todo el resumen cabe sin desplazar.
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(480, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> openSummary(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(signOutEntryLabel));
    await tester.pumpAndSettle();
  }

  final confirmButton = find.widgetWithText(FilledButton, signOutConfirmLabel);

  /// Confirma y deja pasar las esperas acotadas del cierre: el
  /// almacenamiento de estas pruebas nunca termina de abrir.
  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(confirmButton);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  void expectNothingOf(Account account) {
    expect(find.textContaining(account.name), findsNothing);
    expect(find.textContaining(account.id), findsNothing);
    expect(find.textContaining(ranchOne.name), findsNothing);
    expect(find.textContaining(ranchOne.id), findsNothing);
  }

  testWidgets('el resumen dice cuántos pendientes hay, que se conservan y '
      'qué se pierde sin respaldo', (tester) async {
    useTallSurface(tester);
    establish();
    participant.work = const PendingWork(unsent: 2, open: 1, drafts: 1);
    await openSummary(tester);

    expect(find.text(signOutTitle), findsWidgets);
    expect(
      find.textContaining(
        'Tiene 2 capturas sin enviar, 1 captura que el servidor ya recibió '
        'y sigue abierta y 1 borrador.',
      ),
      findsOneWidget,
    );
    // El almacenamiento de la prueba no abre: se dice que puede haber más.
    expect(find.textContaining('Puede haber más'), findsOneWidget);
    expect(find.text(signOutKeptText), findsOneWidget);
    expect(find.text(lossWarningTitle), findsOneWidget);
    expect(find.text(lossWarningText), findsOneWidget);
    expect(lossWarningText, contains('desinstalas'));
    expect(lossWarningText, contains('pierdes'));
    expect(lossWarningText, contains('ni renueva los 7 días'));
    // Retirar una copia de consulta es otra acción; hoy no hay cuál.
    expect(find.text(consultCopyText), findsOneWidget);
    expect(find.text(consultCopyUnavailableText), findsOneWidget);
    expect(find.text(consultCopyRemoveLabel), findsNothing);
    // Tener pendientes no impide cerrar.
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);
    // El resumen no nombra a la cuenta ni al rancho.
    expectNothingOf(fakeAccount);
    expect(participant.counted.single.accountId, fakeAccount.id);
  });

  testWidgets('no se puede confirmar antes de ver el conteo, y contar no '
      'impide cerrar', (tester) async {
    useTallSurface(tester);
    establish();
    participant
      ..work = const PendingWork(unsent: 2)
      ..gate = Completer<void>();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(signOutEntryLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Reglas 2.5: primero se indica cuántos hay.
    expect(find.text(signOutCountingLabel), findsOneWidget);
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNull);

    participant.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('2 capturas sin enviar'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);

    // Si un módulo no responde, el conteo se rinde y se puede cerrar.
    await tester.tap(find.text(signOutCancelLabel));
    await tester.pumpAndSettle();
    participant.gate = Completer<void>();
    await tester.tap(find.text(signOutEntryLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNull);
    await tester.pump(SessionExitController.stepLimit);
    await tester.pumpAndSettle();
    expect(find.textContaining('No se pudo contar'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);
  });

  testWidgets('«Seguir en mi cuenta» no cierra nada', (tester) async {
    useTallSurface(tester);
    establish();
    await openSummary(tester);
    await tester.tap(find.text(signOutCancelLabel));
    await tester.pumpAndSettle();

    expect(find.text(signOutEntryLabel), findsOneWidget);
    expect(session.state, isA<ActiveSession>());
    expect(revoker.revoked, isEmpty);
    expect(credentials.surrendered, isEmpty);
  });

  testWidgets('al confirmar queda la pantalla de acceso con el resultado, '
      'sin nombres ni conteos', (tester) async {
    useTallSurface(tester);
    establish();
    participant.work = const PendingWork(unsent: 2);
    await openSummary(tester);
    await confirm(tester);

    expect(session.state, isA<NoSession>());
    expect(find.text('Inicio de sesión'), findsOneWidget);
    expect(find.text(exitNoticeTitle), findsOneWidget);
    expect(find.textContaining('sigue guardado y cifrado'), findsOneWidget);
    expect(
      find.textContaining('El servidor confirmó el cierre.'),
      findsOneWidget,
    );
    expectNothingOf(fakeAccount);
    expect(find.textContaining('2 capturas'), findsNothing);
    expect(revoker.revoked, [_token]);
    expect(participant.released, [fakeAccount.id]);

    // Descartar el resultado deja la advertencia de no desinstalar.
    await tester.tap(find.text(exitNoticeDismissLabel));
    await tester.pumpAndSettle();
    expect(find.text(exitNoticeTitle), findsNothing);
    expect(find.text(deviceWorkTitle(RetainedWork.some)), findsOneWidget);
    expect(find.textContaining('No desinstales OviApp'), findsOneWidget);
    expectNothingOf(fakeAccount);
  });

  testWidgets('sin nada pendiente no queda advertencia', (tester) async {
    useTallSurface(tester);
    establish();
    // Ni la base ni otros módulos reportan algo, pero la base no abrió: no
    // se puede afirmar que no quedaba nada.
    await openSummary(tester);
    expect(find.textContaining('No se pudo contar'), findsOneWidget);
    await confirm(tester);
    expect(find.text(exitNoticeTitle), findsOneWidget);
    await tester.tap(find.text(exitNoticeDismissLabel));
    await tester.pumpAndSettle();
    expect(find.text(deviceWorkTitle(RetainedWork.possible)), findsOneWidget);
  });

  testWidgets('sin red: se cierra aquí, se dice que no se confirmó y se '
      'completa al reintentar', (tester) async {
    useTallSurface(tester);
    establish();
    revoker.result = RemoteRevocation.unreachable;
    await openSummary(tester);
    await confirm(tester);

    expect(find.text('Inicio de sesión'), findsOneWidget);
    expect(
      find.textContaining('No se pudo confirmar el cierre en el servidor'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Se completará cuando haya conexión'),
      findsOneWidget,
    );
    expect(credentials.tokens.containsKey(fakeAccount.id), isFalse);
    expect(store.named('logout_'), hasLength(1));

    await tester.tap(find.text(exitNoticeDismissLabel));
    await tester.pumpAndSettle();
    expect(find.text(pendingClosureTitle), findsOneWidget);

    revoker.result = RemoteRevocation.confirmed;
    await tester.tap(find.text(pendingClosureRetryLabel));
    await tester.pumpAndSettle();
    expect(find.text(pendingClosureTitle), findsNothing);
    expect(store.named('logout_'), isEmpty);
    expect(revoker.revoked, [_token, _token]);
  });

  testWidgets('mientras el servidor responde, la pantalla de acceso ya está '
      'y el aviso lo dice', (tester) async {
    useTallSurface(tester);
    establish();
    revoker.pending = Completer<void>();
    await openSummary(tester);
    await confirm(tester);

    expect(find.text('Inicio de sesión'), findsOneWidget);
    expect(
      find.textContaining('Confirmando el cierre con el servidor'),
      findsOneWidget,
    );
    expect(find.text(exitNoticeDismissLabel), findsNothing);

    revoker.pending!.complete();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('El servidor confirmó el cierre.'),
      findsOneWidget,
    );
    expect(find.text(exitNoticeDismissLabel), findsOneWidget);
  });

  testWidgets('A → B: B no ve rastro de A ni puede volver a sus pantallas', (
    tester,
  ) async {
    useTallSurface(tester);
    establish();
    participant.work = const PendingWork(unsent: 3);
    await openSummary(tester);
    await confirm(tester);

    establish(_accountB);
    await tester.pumpAndSettle();
    // Entra bloqueada y sin el aviso del cierre anterior.
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    expect(find.text(exitNoticeTitle), findsNothing);
    expect(find.text(deviceWorkTitle(RetainedWork.some)), findsNothing);
    expectNothingOf(fakeAccount);

    await unlockTestSession(tester);
    // El navegador es nuevo: no queda el resumen de A ni su destino.
    expect(find.text('Cuenta: ${_accountB.name}'), findsOneWidget);
    expect(find.text(signOutTitle), findsNothing);
    expect(find.textContaining(fakeAccount.name), findsNothing);
    expect(find.textContaining('3 capturas'), findsNothing);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(navigator.canPop(), isFalse);

    // El resumen de B cuenta solo lo de B.
    participant.work = const PendingWork();
    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(signOutEntryLabel));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 capturas'), findsNothing);
    expect(participant.counted.last.accountId, _accountB.id);
    expect(participant.released, [fakeAccount.id]);
  });

  testWidgets('sin acceso verificable se puede cerrar sesión sin ver nada '
      'de la cuenta', (tester) async {
    useTallSurface(tester);
    establish();
    participant.work = const PendingWork(unsent: 1);
    await tester.pumpWidget(app(protection: false));
    await tester.pumpAndSettle();

    expect(find.text('Acceso offline no disponible'), findsOneWidget);
    expectNothingOf(fakeAccount);
    await tester.tap(find.text(signOutEntryLabel));
    await tester.pumpAndSettle();

    expect(find.text(lossWarningTitle), findsOneWidget);
    expect(find.text('Acceso offline no disponible'), findsNothing);
    expectNothingOf(fakeAccount);

    await tester.tap(find.text(signOutCancelLabel));
    await tester.pumpAndSettle();
    expect(find.text('Acceso offline no disponible'), findsOneWidget);
    expect(session.state, isA<ActiveSession>());

    await tester.tap(find.text(signOutEntryLabel));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(session.state, isA<NoSession>());
    expect(find.text('Inicio de sesión'), findsOneWidget);
    expect(find.text(exitNoticeTitle), findsOneWidget);
    expect(revoker.revoked, [_token]);
  });

  testWidgets('A-22: al vencer los 7 días se bloquea el negocio y se puede '
      'cambiar de cuenta conservando lo guardado', (tester) async {
    useTallSurface(tester);
    final clock = _Clock();
    establish();
    await tester.pumpWidget(app(navigation: navigationWith(clock: clock)));
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    expect(find.text('Cuenta: ${fakeAccount.name}'), findsOneWidget);
    // Con acceso, la salida está dentro de «Cuenta y rancho», no afuera.
    expect(find.text(signOutEntryLabel), findsNothing);

    clock.elapsed = const Duration(days: 7);
    await tester.pump(const Duration(minutes: 6));
    await tester.pumpAndSettle();
    expect(find.text('Autorización offline vencida'), findsOneWidget);
    expectNothingOf(fakeAccount);

    await tester.tap(find.text(signOutEntryLabel));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(find.text('Inicio de sesión'), findsOneWidget);
    expect(find.textContaining('sigue guardado y cifrado'), findsOneWidget);
    expect(store.named('work_'), hasLength(1));

    // Otra cuenta entra en el mismo teléfono y no ve nada de la anterior.
    clock.elapsed = Duration.zero;
    establish(_accountB);
    await tester.pumpAndSettle();
    expectNothingOf(fakeAccount);
    expect(find.text(exitNoticeTitle), findsNothing);
  });

  testWidgets('bloqueada: con desbloqueo disponible primero se desbloquea; '
      'sin él se puede salir', (tester) async {
    useTallSurface(tester);
    establish();
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    expect(find.text('Desbloquear'), findsOneWidget);
    expect(find.text(signOutEntryLabel), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    session.clear();
    establish();
    await tester.pumpWidget(
      KeyedSubtree(
        key: const ValueKey('sin-desbloqueo'),
        child: app(navigation: navigationWith(unlock: null)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sesión bloqueada'), findsOneWidget);
    expect(find.text('Desbloquear'), findsNothing);
    expect(find.text(signOutEntryLabel), findsOneWidget);
    expectNothingOf(fakeAccount);

    await tester.tap(find.text(signOutEntryLabel));
    await tester.pumpAndSettle();
    expect(find.textContaining('No se pudo contar'), findsOneWidget);
    await confirm(tester);
    expect(session.state, isA<NoSession>());
    expect(find.text('Inicio de sesión'), findsOneWidget);
  });

  testWidgets('un almacén protegido que no responde no impide cerrar', (
    tester,
  ) async {
    useTallSurface(tester);
    establish();
    await openSummary(tester);
    store.hang = Completer<void>();

    await tester.tap(confirmButton);
    await tester.pump();
    expect(session.state, isA<ActiveSession>());
    expect(find.text(signOutProgressLabel), findsOneWidget);
    await tester.pump(SessionExitController.stepLimit);
    await tester.pump();
    expect(session.state, isA<NoSession>());
    await tester.pumpAndSettle();
    expect(find.text('Inicio de sesión'), findsOneWidget);
    expect(find.text(exitNoticeTitle), findsOneWidget);

    // El servidor recibe la revocación aunque nada se pudo guardar.
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(revoker.revoked, [_token]);
    expect(
      find.textContaining('El servidor confirmó el cierre.'),
      findsOneWidget,
    );
  });

  testWidgets('la advertencia de trabajo sin enviar sigue tras reabrir la '
      'aplicación, sin decir de quién es', (tester) async {
    useTallSurface(tester);
    await SessionExitRecords(store).markWork(fakeAccount.id, RetainedWork.some);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Inicio de sesión'), findsOneWidget);
    expect(find.text(deviceWorkTitle(RetainedWork.some)), findsOneWidget);
    expect(find.text(deviceWorkMessage(RetainedWork.some)), findsOneWidget);
    expect(find.text(exitNoticeTitle), findsNothing);
    expectNothingOf(fakeAccount);
    // Es una advertencia, no algo que se pueda descartar o borrar.
    expect(find.text(exitNoticeDismissLabel), findsNothing);
  });

  testWidgets('limpiar rastros vacía imágenes en memoria y el portapapeles', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: Image.asset('assets/ovi_logo.png')),
    );
    expect(imageCache.liveImageCount, greaterThan(0));

    clearVolatileTraces();
    await tester.pump();

    expect(imageCache.liveImageCount, 0);
    expect(imageCache.currentSize, 0);
    expect(imageCache.pendingImageCount, 0);
    final clipboard = calls.singleWhere(
      (call) => call.method == 'Clipboard.setData',
    );
    expect(clipboard.arguments, {'text': ''});
  });

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('360×640 con escala de texto $scale: el resumen y el aviso '
        'no se desbordan y se puede confirmar', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      establish();
      participant.work = const PendingWork(unsent: 12, open: 3, drafts: 4);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await tester.tap(find.text('Cuenta y rancho'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(signOutEntryLabel),
        80,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text(signOutEntryLabel));
      await tester.pumpAndSettle();
      expect(find.text(signOutEntryLabel).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await tester.tap(find.text(signOutEntryLabel));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));

      // Confirmar y cancelar quedan a la mano sin desplazar el texto.
      expect(confirmButton.hitTestable(), findsOneWidget);
      expect(find.text(signOutCancelLabel).hitTestable(), findsOneWidget);
      // Y el texto completo se puede leer desplazando.
      await tester.scrollUntilVisible(
        find.text(consultCopyUnavailableText),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await confirm(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(exitNoticeTitle), findsOneWidget);
      // El formulario de acceso sigue alcanzable debajo del aviso.
      expect(find.text('Inicio de sesión'), findsOneWidget);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    });
  }
}
