import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/auth/account_security_services.dart';
import 'package:ovimobile/auth/auth_page.dart';
import 'package:ovimobile/auth/auth_services.dart';
import 'package:ovimobile/auth/contact_change_page.dart';
import 'package:ovimobile/auth/preview_account_security_services.dart';
import 'package:ovimobile/auth/recovery_page.dart';
import 'package:ovimobile/main.dart' as app;

typedef Preview = PreviewAccountSecurityServices;

void main() {
  testWidgets('Normal startup does not expose either walkthrough', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();
    expect(find.text('Recuperar cuenta'), findsNothing);
    expect(find.text('Demostrar cambio de contacto'), findsNothing);
  });

  testWidgets(
    'Recovery validates, shows a generic response and returns to login',
    (tester) async {
      late String code;
      await _openSecurityPage(
        tester,
        RecoveryPage(
          service: Preview(onEvidence: (_, _, value) => code = value),
        ),
      );
      expect(find.byType(RecoveryPage), findsOneWidget);
      await _tap(tester, 'Solicitar recuperación');
      expect(find.textContaining('Escribe un correo válido'), findsOneWidget);
      await _enter(tester, 'recovery-identifier', Preview.exampleEmail);
      await _tap(tester, 'Solicitar recuperación', waitsForPreview: true);
      expect(find.textContaining('Si los datos corresponden'), findsOneWidget);
      await _enter(tester, 'recovery-code', 'incorrecto');
      await _enter(tester, 'recovery-password', 'corta');
      await _tap(tester, 'Simular recuperación');
      expect(find.text('Usa entre 15 y 128 caracteres.'), findsOneWidget);
      await _enter(tester, 'recovery-password', 'nueva frase ficticia');
      await _tap(tester, 'Simular recuperación', waitsForPreview: true);
      expect(find.textContaining('No se pudo confirmar'), findsOneWidget);
      await _enter(tester, 'recovery-code', code);
      await _tap(tester, 'Simular recuperación', waitsForPreview: true);
      expect(
        find.textContaining('Recuperación simulada de la misma cuenta'),
        findsOneWidget,
      );
      _expectAutofillFinishedWithoutSaving(tester);
      await _tap(tester, 'Volver a inicio de sesión');
      expect(find.text('Inicio de sesión'), findsOneWidget);
      await _tap(tester, 'Registrarme');
      expect(find.text('Registro'), findsOneWidget);
      expect(find.text('Recuperar cuenta'), findsNothing);
    },
  );

  testWidgets(
    'An in-flight recovery request blocks duplicate submissions and can retry',
    (tester) async {
      final service = _PendingRecovery();
      await tester.pumpWidget(
        MaterialApp(home: RecoveryPage(service: service)),
      );
      await _enter(tester, 'recovery-identifier', Preview.exampleEmail);
      final button = find.widgetWithText(
        FilledButton,
        'Solicitar recuperación',
      );
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      expect(service.calls, 1);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      service.result.complete(const ChallengeUnavailable());
      await tester.pumpAndSettle();
      expect(find.textContaining('no pudo continuar'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    },
  );

  for (final (field, invalid, valid, error) in [
    ('Nuevo teléfono', '555', '+12025550123', 'Incluye + y código de país.'),
    (
      'Nuevo correo',
      'sin-arroba',
      'nuevo@example.invalid',
      'Escribe un correo válido.',
    ),
  ]) {
    testWidgets(
      'Contact walkthrough validates and confirms ${field.toLowerCase()}',
      (tester) async {
        late String code;
        await _openSecurityPage(
          tester,
          ContactChangePage(
            service: Preview(onEvidence: (_, _, value) => code = value),
          ),
        );
        expect(find.byType(ContactChangePage), findsOneWidget);
        await _enter(tester, 'contact-password', Preview.examplePassword);
        await _enter(tester, 'contact-factor', 'incorrecto');
        await _tap(tester, 'Comprobar reautenticación', waitsForPreview: true);
        expect(find.textContaining('No se pudo confirmar'), findsOneWidget);
        await _enter(tester, 'contact-factor', Preview.exampleSecondFactor);
        await _tap(tester, 'Comprobar reautenticación', waitsForPreview: true);
        if (field == 'Nuevo correo') {
          await _tap(tester, 'Teléfono');
          await _tap(tester, 'Correo electrónico');
        }
        final contact = find.widgetWithText(TextFormField, field);
        await tester.enterText(contact, invalid);
        await _tap(tester, 'Preparar cambio simulado');
        expect(find.text(error), findsOneWidget);
        await tester.enterText(contact, valid);
        await _tap(tester, 'Preparar cambio simulado', waitsForPreview: true);
        await _enter(tester, 'contact-code', code);
        await _tap(tester, 'Confirmar cambio simulado', waitsForPreview: true);
        expect(find.textContaining('Cambio simulado.'), findsOneWidget);
        await _tap(tester, 'Volver a la demostración');
        expect(find.text('Inicio de sesión'), findsOneWidget);
      },
    );
  }

  testWidgets('Both identifiers produce the same public recovery UI', (
    tester,
  ) async {
    final suppliedCodes = <String>[];
    for (final identifier in [Preview.exampleEmail, 'otro@example.invalid']) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(identifier),
          home: RecoveryPage(
            service: Preview(
              onEvidence: (_, _, code) => suppliedCodes.add(code),
            ),
          ),
        ),
      );
      await _enter(tester, 'recovery-identifier', identifier);
      await _tap(tester, 'Solicitar recuperación', waitsForPreview: true);
      expect(find.textContaining('Si los datos corresponden'), findsOneWidget);
      expect(find.text(suppliedCodes.single), findsNothing);
      final code = find.byKey(const ValueKey('recovery-code'));
      final editable = tester.widget<EditableText>(
        find.descendant(of: code, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);
      expect(editable.enableSuggestions, isFalse);
      await _enter(tester, 'recovery-code', 'incorrecto');
      await _enter(tester, 'recovery-password', 'nueva frase ficticia');
      await _tap(tester, 'Simular recuperación', waitsForPreview: true);
      expect(find.textContaining('No se pudo confirmar'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Recovery disables confirmation automatically at expiration with enlarged text',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: RecoveryPage(service: Preview()),
        ),
      );
      await _enter(tester, 'recovery-identifier', Preview.exampleEmail);
      await _tap(tester, 'Solicitar recuperación', waitsForPreview: true);
      await tester.pump(const Duration(minutes: 10, seconds: 1));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, 'Simular recuperación');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(find.textContaining('venció'), findsOneWidget);
      await _tap(tester, 'Volver a la solicitud');
      expect(find.byKey(const ValueKey('recovery-identifier')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Contact can retry an exception and blocks duplicate confirmation',
    (tester) async {
      final service = _RecoverableContact();
      await tester.pumpWidget(
        MaterialApp(home: ContactChangePage(service: service)),
      );
      _expectPasswordAutofill(
        tester,
        'contact-password',
        AutofillHints.password,
      );
      const exactPassword = '  frase ficticia 🔑 e\u0301  ';
      await _enter(tester, 'contact-password', exactPassword);
      await _enter(tester, 'contact-factor', Preview.exampleSecondFactor);
      await _tap(tester, 'Comprobar reautenticación', waitsForPreview: true);
      expect(service.password, exactPassword);
      expect(find.textContaining('No se pudo confirmar'), findsOneWidget);
      await _enter(tester, 'contact-password', Preview.examplePassword);
      await _tap(tester, 'Comprobar reautenticación', waitsForPreview: true);
      _expectAutofillFinishedWithoutSaving(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nuevo teléfono'),
        '+12025550123',
      );
      await _tap(tester, 'Preparar cambio simulado');
      expect(find.textContaining('no pudo continuar'), findsOneWidget);
      await _tap(tester, 'Preparar cambio simulado', waitsForPreview: true);
      await _enter(tester, 'contact-code', 'incorrecto');
      final confirm = find.widgetWithText(
        FilledButton,
        'Confirmar cambio simulado',
      );
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expect(service.confirmations, 1);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      service.result.complete(SecurityOutcome.exhausted);
      await tester.pumpAndSettle();
      expect(find.textContaining('Agotaste'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await _tap(tester, 'Repetir reautenticación');
      expect(find.byKey(const ValueKey('contact-password')), findsOneWidget);
    },
  );

  testWidgets(
    'Recovery ignores duplicate confirmation and a late response after back',
    (tester) async {
      final service = _PendingConfirmation();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => RecoveryPage(service: service),
                ),
              ),
              child: const Text('Abrir recorrido'),
            ),
          ),
        ),
      );
      await _tap(tester, 'Abrir recorrido');
      await _enter(tester, 'recovery-identifier', Preview.exampleEmail);
      await _tap(tester, 'Solicitar recuperación', waitsForPreview: true);
      _expectPasswordAutofill(
        tester,
        'recovery-password',
        AutofillHints.newPassword,
      );
      await _enter(tester, 'recovery-code', 'incorrecto');
      const exactPassword = '  nueva frase ficticia 🔑 e\u0301  ';
      await _enter(tester, 'recovery-password', exactPassword);
      final confirm = find.widgetWithText(FilledButton, 'Simular recuperación');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expect(service.calls, 1);
      expect(service.password, exactPassword);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.pageBack();
      await tester.pump(const Duration(milliseconds: 400));
      service.result.complete(SecurityOutcome.unavailable);
      await tester.pumpAndSettle();
      expect(find.text('Abrir recorrido'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _openSecurityPage(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(
    MaterialApp(
      home: const AuthPage.signIn(),
      initialRoute: '/seguridad',
      routes: {'/seguridad': (_) => page},
    ),
  );
  await tester.pumpAndSettle();
}

void _expectPasswordAutofill(WidgetTester tester, String key, String hint) {
  final field = find.byKey(ValueKey(key));
  final editable = tester.widget<EditableText>(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
  final group = tester.widget<AutofillGroup>(
    find.ancestor(of: field, matching: find.byType(AutofillGroup)),
  );
  expect(group.onDisposeAction, AutofillContextAction.cancel);
  expect(editable.autofillHints, [hint]);
  expect(editable.enableInteractiveSelection, isTrue);
}

void _expectAutofillFinishedWithoutSaving(WidgetTester tester) {
  final finish = tester.testTextInput.log.where(
    (call) => call.method == 'TextInput.finishAutofillContext',
  );
  expect(finish, isNotEmpty);
  expect(finish.map((call) => call.arguments), everyElement(false));
}

Future<void> _tap(
  WidgetTester tester,
  String label, {
  bool waitsForPreview = false,
}) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  if (waitsForPreview) await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
}

class _PendingRecovery extends Preview {
  final result = Completer<ChallengeResult>();
  int calls = 0;

  @override
  Future<ChallengeResult> requestRecovery(String identifier) {
    calls++;
    return result.future;
  }
}

class _RecoverableContact extends Preview {
  final result = Completer<SecurityOutcome>();
  int requests = 0;
  int confirmations = 0;
  String? password;

  @override
  Future<SecurityOutcome> reauthenticate(String password, String secondFactor) {
    this.password = password;
    return super.reauthenticate(password, secondFactor);
  }

  @override
  Future<ChallengeResult> requestContactChange(
    ContactChannel channel,
    String newValue,
  ) async {
    if (requests++ == 0) throw Exception('Interrupción simulada');
    return super.requestContactChange(channel, newValue);
  }

  @override
  Future<SecurityOutcome> confirmContactChange(
    SecurityChallenge challenge,
    String code,
  ) {
    confirmations++;
    return result.future;
  }
}

class _PendingConfirmation extends Preview {
  final result = Completer<SecurityOutcome>();
  int calls = 0;
  String? password;

  @override
  Future<SecurityOutcome> completeRecovery({
    required SecurityChallenge challenge,
    required String code,
    required String newPassword,
  }) {
    calls++;
    password = newPassword;
    return result.future;
  }
}
