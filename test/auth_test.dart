import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/auth/auth_page.dart';
import 'package:ovimobile/auth/auth_services.dart';
import 'package:ovimobile/auth/preview_auth_services.dart';
import 'package:ovimobile/auth/verification_page.dart';
import 'package:ovimobile/main.dart' as app;
import 'package:ovimobile/main_dev.dart' as dev;

void main() {
  testWidgets('El arranque normal conserva la bienvenida sin simulador', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();
    expect(
      find.text('El trabajo de tu rancho, en un solo lugar.'),
      findsOneWidget,
    );
    expect(find.text('Iniciar sesión'), findsNothing);
    expect(find.text('Registrarme'), findsNothing);
    expect(find.byType(AuthPage), findsNothing);
  });

  testWidgets('La entrada de desarrollo permite abrir ambos formularios', (
    tester,
  ) async {
    dev.main();
    await tester.pumpAndSettle();
    expect(
      find.text('Demostración de acceso. Usa datos de ejemplo.'),
      findsOneWidget,
    );
    for (final (button, title) in [
      ('Iniciar sesión', 'Inicio de sesión'),
      ('Registrarme', 'Registro'),
    ]) {
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(
      find.text('El trabajo de tu rancho, en un solo lugar.'),
      findsOneWidget,
    );
  });

  testWidgets('Registro valida obligatorios y formato de correo', (
    tester,
  ) async {
    await _openForm(tester, register: true);
    await _tap(tester, find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(find.text('Escribe tu nombre.'), findsOneWidget);
    expect(find.text('Escribe tu correo electrónico.'), findsOneWidget);
    expect(find.text('Escribe tu teléfono.'), findsOneWidget);
    expect(find.text('Escribe tu contraseña.'), findsOneWidget);

    await tester.enterText(_field('Correo electrónico'), 'correo-inválido');
    await _tap(tester, find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(find.text('Escribe un correo electrónico válido.'), findsOneWidget);
  });

  testWidgets('Registro comprueba los límites de los campos', (tester) async {
    final access = _PendingRegistration();
    await _openForm(tester, register: true, access: access);
    final submit = find.text('Continuar');
    for (final (name, email, phone, password) in [
      ('A', '${'x' * 243}@example.com', '+${'1' * 16}', 'a' * 14),
      ('x' * 121, '${'x' * 243}@example.com', '5550100100', 'a' * 129),
    ]) {
      await _enter(tester, 'Nombre', name);
      await _enter(tester, 'Correo electrónico', email);
      await _enter(tester, 'Teléfono', phone);
      await _enter(tester, 'Contraseña', password);
      await _tap(tester, submit);
      await tester.pumpAndSettle();
      expect(find.text('Usa entre 2 y 120 caracteres.'), findsOneWidget);
      expect(find.text('Usa hasta 254 caracteres.'), findsOneWidget);
      expect(
        find.text('Usa + y hasta 15 dígitos, con código de país.'),
        findsOneWidget,
      );
      expect(find.text('Usa entre 15 y 128 caracteres.'), findsOneWidget);
      expect(access.calls, 0);
    }
    final email = '${'x' * 242}@example.com';
    final phone = '+${'1' * 15}';
    await _enter(tester, 'Nombre', 'á' * 120);
    await _enter(tester, 'Correo electrónico', email);
    await _enter(tester, 'Teléfono', phone);
    for (final password in [' ${'a' * 13} ', 'a' * 128]) {
      await _enter(tester, 'Contraseña', password);
      await _tap(tester, submit);
      await tester.pumpAndSettle();
      expect(find.textContaining('Revisa tu conexión'), findsOneWidget);
      expect(access.password, password);
      expect(_value(tester, 'Contraseña'), password);
      expect(_value(tester, 'Nombre'), 'á' * 120);
      expect(_value(tester, 'Correo electrónico'), email);
      expect(_value(tester, 'Teléfono'), phone);
    }
    expect(access.calls, 2);
  });

  testWidgets('Inicio de sesión bloquea el reenvío y conserva los datos', (
    tester,
  ) async {
    final access = _PendingSignIn();
    await _openForm(tester, register: false, access: access);
    final submit = find.widgetWithText(FilledButton, 'Iniciar sesión');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    const label = 'Teléfono o correo electrónico';
    expect(
      find.text('Escribe tu teléfono o correo electrónico.'),
      findsOneWidget,
    );
    expect(access.calls, 0);
    await tester.enterText(_field(label), 'campo@example.com');
    await tester.enterText(_field('Contraseña'), ' corta ');
    await tester.tap(submit);
    await tester.pump();

    expect(access.calls, 1);
    expect(access.identifier, 'campo@example.com');
    expect(access.password, ' corta ');
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);

    access.response.complete(AccessResult.invalidCredentials);
    await tester.pumpAndSettle();
    expect(
      find.text('Revisa los datos que ingresaste y vuelve a intentarlo.'),
      findsOneWidget,
    );
    expect(_value(tester, label), 'campo@example.com');
    expect(_value(tester, 'Contraseña'), ' corta ');
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
  });

  testWidgets('Inicio de sesión exige código de país y acepta teléfono', (
    tester,
  ) async {
    final access = _PendingSignIn();
    await _openForm(tester, register: false, access: access);
    const label = 'Teléfono o correo electrónico';
    final submit = find.widgetWithText(FilledButton, 'Iniciar sesión');
    await _enter(tester, label, '5550100100');
    await _enter(tester, 'Contraseña', 'corta');
    await _tap(tester, submit);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('teléfono con + y código de país'),
      findsOneWidget,
    );
    expect(access.calls, 0);

    await _enter(tester, label, ' +12025550100 ');
    await _tap(tester, submit);
    expect(access.identifier, '+12025550100');
    access.response.complete(AccessResult.invalidCredentials);
    await tester.pumpAndSettle();
    expect(_value(tester, label), ' +12025550100 ');
    expect(_value(tester, 'Contraseña'), 'corta');
  });

  testWidgets('Registro abre verificación y cada medio conserva su estado', (
    tester,
  ) async {
    await _openForm(tester, register: true);
    await tester.enterText(_field('Nombre'), 'Persona de ejemplo');
    await tester.enterText(_field('Correo electrónico'), 'campo@example.com');
    await tester.enterText(_field('Teléfono'), '+12025550100');
    await tester.enterText(_field('Contraseña'), 'clave de ejemplo');
    await _tap(tester, find.text('Continuar'));
    await _finishPreview(tester);

    expect(find.byType(VerificationPage), findsOneWidget);
    expect(find.text('Pendiente de verificar'), findsNWidgets(2));
    await tester.tap(find.text('Solicitar código').first);
    await _finishPreview(tester);
    await tester.tap(find.text('Reenviar código'));
    await _finishPreview(tester);

    await tester.enterText(_field('Código de correo'), '000000');
    await tester.tap(find.text('Verificar correo'));
    await _finishPreview(tester);
    expect(
      find.text('Revisa el código y reintenta, o solicita uno nuevo.'),
      findsOneWidget,
    );
    expect(_value(tester, 'Código de correo'), '000000');

    await tester.enterText(_field('Código de correo'), '123456');
    await tester.tap(find.text('Verificar correo'));
    await _finishPreview(tester);
    expect(find.text('Verificado en la simulación'), findsOneWidget);
    expect(find.text('Pendiente de verificar'), findsOneWidget);

    await tester.tap(find.text('Solicitar código'));
    await _finishPreview(tester);
    await tester.enterText(_field('Código de teléfono'), '123456');
    final verifyPhone = find.text('Verificar teléfono');
    await tester.ensureVisible(verifyPhone);
    await tester.tap(verifyPhone);
    await _finishPreview(tester);
    expect(find.text('Verificado en la simulación'), findsNWidgets(2));
  });

  testWidgets('Permite reintentar cuando falla el envío del código', (
    tester,
  ) async {
    final service = _RetryVerification();
    await tester.pumpWidget(
      MaterialApp(
        home: VerificationPage(
          email: 'campo@example.com',
          phone: '5550100100',
          service: service,
        ),
      ),
    );

    await tester.tap(find.text('Solicitar código').first);
    await tester.pumpAndSettle();
    expect(find.text('Reintentar envío'), findsOneWidget);
    expect(find.text('Pendiente de verificar'), findsNWidgets(2));

    await tester.tap(find.text('Reintentar envío'));
    await tester.pumpAndSettle();
    expect(_field('Código de correo'), findsOneWidget);
    expect(find.text('Reenviar código'), findsOneWidget);
  });
}

Future<void> _openForm(
  WidgetTester tester, {
  required bool register,
  AccessService access = const PreviewAuthServices(),
}) => tester.pumpWidget(
  MaterialApp(
    home: AuthPage(
      register: register,
      access: access,
      verification: const PreviewAuthServices(),
    ),
  ),
);

Finder _field(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(TextFormField));

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = _field(label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
}

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.tap(button);
}

String _value(WidgetTester tester, String label) => tester
    .widget<EditableText>(
      find.descendant(of: _field(label), matching: find.byType(EditableText)),
    )
    .controller
    .text;

Future<void> _finishPreview(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

class _PendingSignIn extends PreviewAuthServices {
  final response = Completer<AccessResult>();
  int calls = 0;
  String? identifier;
  String? password;

  @override
  Future<AccessResult> signIn({
    required String identifier,
    required String password,
  }) {
    calls++;
    this.identifier = identifier;
    this.password = password;
    return response.future;
  }
}

class _PendingRegistration extends PreviewAuthServices {
  int calls = 0;
  String? password;

  @override
  Future<AccessResult> register({
    required String name,
    required String email,
    required String phone,
    required String password,
  }) async {
    calls++;
    this.password = password;
    return AccessResult.unavailable;
  }
}

class _RetryVerification extends PreviewAuthServices {
  int _attempts = 0;

  @override
  Future<bool> sendCode(ContactChannel channel, String contact) async =>
      ++_attempts > 1;
}
