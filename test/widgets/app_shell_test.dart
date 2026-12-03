import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/connection_status.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/navigation/context_bar.dart';
import 'package:ovimobile/navigation/app_shell.dart';
import 'package:ovimobile/pages/home_page.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/fixtures.dart';

Future<void> openAccountTab(WidgetTester tester) async {
  await tester.tap(find.text('Cuenta y rancho'));
  await tester.pumpAndSettle();
}

Future<void> openHomeTab(WidgetTester tester) async {
  await tester.tap(find.text('Inicio'));
  await tester.pumpAndSettle();
}

void main() {
  group('Contexto de cuenta y rancho', () {
    testWidgets('arranca sin sesión con ambos textos de contexto', (
      tester,
    ) async {
      await pumpOviApp(tester);
      expect(find.text(noSessionText), findsOneWidget);
      expect(find.text(noActiveRanchText), findsOneWidget);
      expect(find.text(welcomeText), findsOneWidget);

      await openAccountTab(tester);
      expect(find.text(noSessionText), findsOneWidget);
      expect(find.text('Todavía no hay una sesión iniciada.'), findsOneWidget);
      expect(
        find.textContaining('El inicio de sesión aún no está disponible'),
        findsOneWidget,
      );
    });

    testWidgets('con sesión la barra muestra cuenta y rancho al navegar', (
      tester,
    ) async {
      final session = twoRanchSession()..selectRanch(ranchOne.id);
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session);

      expect(find.text('Cuenta: Persona Ficticia'), findsOneWidget);
      expect(find.text('Rancho activo: Rancho Ficticio Uno'), findsOneWidget);

      await openAccountTab(tester);
      expect(find.text('Cuenta: Persona Ficticia'), findsOneWidget);
      expect(find.text('Rancho activo: Rancho Ficticio Uno'), findsOneWidget);
      expect(find.text('Perfil: Dueño · Rancho activo'), findsOneWidget);
      expect(find.text('Perfil: Trabajador'), findsOneWidget);

      await openHomeTab(tester);
      expect(find.text('Rancho activo: Rancho Ficticio Uno'), findsOneWidget);
    });

    testWidgets('el contexto abre el selector de ranchos', (tester) async {
      final session = twoRanchSession()..selectRanch(ranchOne.id);
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session);

      await tester.tap(find.text('Cambiar de rancho'));
      await tester.pumpAndSettle();

      expect(find.text('Rancho Ficticio Dos'), findsOneWidget);
      expect(find.text('Cambiar de rancho'), findsNothing);
    });

    testWidgets('cambiar de rancho desde la interfaz actualiza la barra', (
      tester,
    ) async {
      final session = twoRanchSession();
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session);
      expect(find.text(noActiveRanchText), findsOneWidget);

      await openAccountTab(tester);
      expect(
        find.text('Elige el rancho con el que vas a trabajar.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Rancho Ficticio Dos'));
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await openAccountTab(tester);

      expect(find.text('Rancho activo: Rancho Ficticio Dos'), findsOneWidget);
      expect(find.text('Perfil: Trabajador · Rancho activo'), findsOneWidget);
      expect(find.text('Animales'), findsNothing);
      expect((session.state as ActiveSession).effectivePermissions, {
        'PERMISO_PRUEBA_B',
      });

      await tester.tap(find.text('Rancho Ficticio Uno'));
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await openAccountTab(tester);
      expect(find.text('Rancho activo: Rancho Ficticio Uno'), findsOneWidget);
      expect((session.state as ActiveSession).effectivePermissions, {
        'PERMISO_PRUEBA_A',
      });

      // El rancho activo se marca con texto e icono, no solo con color.
      final activeTile = find.ancestor(
        of: find.text('Rancho Ficticio Uno'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(
          of: activeTile,
          matching: find.byIcon(Icons.check_circle),
        ),
        findsOneWidget,
      );
    });

    testWidgets('cuenta sin ranchos muestra estado vacío', (tester) async {
      final session = SessionController()
        ..establish(account: fakeAccount, memberships: const []);
      addTearDown(session.dispose);
      final connection = ConnectionController.notConfigured(
        const ApiNotConfigured(),
      );
      addTearDown(connection.dispose);
      await tester.pumpWidget(
        SessionScope(
          controller: session,
          child: ConnectionScope(
            controller: connection,
            child: const MaterialApp(home: AppShell()),
          ),
        ),
      );
      expect(find.text(noActiveRanchText), findsOneWidget);

      await openAccountTab(tester);
      expect(
        find.textContaining('Para trabajar con tus ovinos'),
        findsOneWidget,
      );
      expect(find.text('Exportación'), findsNothing);
    });

    testWidgets('la interfaz no muestra identificadores internos', (
      tester,
    ) async {
      final session = twoRanchSession()..selectRanch(ranchOne.id);
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session);
      await openAccountTab(tester);
      expect(find.textContaining('rancho-ficticio-1'), findsNothing);
      expect(find.textContaining('cuenta-ficticia-1'), findsNothing);
      expect(find.textContaining('PERMISO_PRUEBA'), findsNothing);
    });
  });

  group('Estado de conexión', () {
    testWidgets('muestra carga mientras se comprueba', (tester) async {
      final pending = Completer<http.Response>();
      await tester.pumpWidget(
        OviApp(
          requireSignIn: false,
          apiConfig: testConfig,
          httpClient: MockClient((_) => pending.future),
        ),
      );
      await tester.pump();
      expect(find.text(ConnectionStatusView.checkingLabel), findsOneWidget);
      expect(
        find.bySemanticsLabel(ConnectionStatusView.checkingLabel),
        findsOneWidget,
      );

      pending.complete(healthOk());
      await tester.pumpAndSettle();
      expect(find.text('Conexión disponible.'), findsOneWidget);
    });

    testWidgets('error de transporte ofrece Reintentar y vuelve a consultar', (
      tester,
    ) async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        if (calls == 1) {
          throw http.ClientException('sin red de prueba');
        }
        return healthOk();
      });
      await pumpOviApp(tester, client: client);

      expect(
        find.text('No fue posible comunicarse con el servidor de OviApp.'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(calls, 1, reason: 'No reintenta por su cuenta.');

      await tester.tap(find.text(ConnectionStatusView.retryLabel));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('Conexión disponible.'), findsOneWidget);
    });

    testWidgets('al navegar no repite la comprobación', (tester) async {
      var calls = 0;
      await pumpOviApp(
        tester,
        client: MockClient((_) async {
          calls++;
          return healthOk();
        }),
      );
      await openAccountTab(tester);
      await openHomeTab(tester);
      expect(calls, 1);
    });

    testWidgets('respuesta fuera de contrato no se toma como éxito', (
      tester,
    ) async {
      // Como responde /api/health/ en OviAPI main: JSON sin envoltorio.
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({'status': 'ok'}),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await pumpOviApp(tester, client: client);
      expect(
        find.text(
          'El servidor respondió de una forma que esta versión no reconoce.',
        ),
        findsOneWidget,
      );
      expect(find.text('Conexión disponible.'), findsNothing);
      expect(find.text(ConnectionStatusView.retryLabel), findsOneWidget);
    });

    testWidgets('error normalizado permite copiar una referencia oculta', (
      tester,
    ) async {
      Object? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': false,
            'error': {
              'code': 'SERVICE_UNAVAILABLE',
              'message': 'Mantenimiento.',
              'details': [],
            },
            'meta': {'request_id': 'req-prueba-503'},
          }),
          503,
          headers: {'x-request-id': 'req-prueba-503'},
        ),
      );
      await pumpOviApp(tester, client: client);
      expect(
        find.text('El servidor de OviApp no está disponible por el momento.'),
        findsOneWidget,
      );
      expect(find.text('Copiar referencia para soporte'), findsOneWidget);
      expect(find.textContaining('SERVICE_UNAVAILABLE'), findsNothing);
      expect(find.textContaining('req-prueba-503'), findsNothing);
      await tester.tap(find.text('Copiar referencia para soporte'));
      await tester.pump();
      expect(copied, {'text': 'req-prueba-503'});
    });

    testWidgets('éxito muestra conexión disponible', (tester) async {
      await pumpOviApp(tester);
      expect(find.text('Conexión disponible.'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    });

    testWidgets('sin configurar no hace solicitudes', (tester) async {
      var calls = 0;
      await pumpOviApp(
        tester,
        config: const ApiNotConfigured(),
        client: MockClient((_) async {
          calls++;
          return healthOk();
        }),
      );
      expect(
        find.text('Esta versión no tiene configurado el servidor de OviApp.'),
        findsOneWidget,
      );
      expect(find.text(ConnectionStatusView.retryLabel), findsNothing);
      expect(calls, 0);
    });

    testWidgets('dirección inválida se informa sin fallar', (tester) async {
      await pumpOviApp(
        tester,
        config: ApiConfig.parse('http://api.example.test'),
      );
      expect(
        find.text('La dirección del servidor de OviApp no es válida.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
