import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';

void main() {
  testWidgets('El acceso valida los campos antes de enviar', (tester) async {
    await tester.pumpWidget(const OviApp());
    await tester.pumpAndSettle();

    expect(find.text('OviApp'), findsOneWidget);
    expect(find.text('Inicio de sesión'), findsOneWidget);
    final action = find.widgetWithText(FilledButton, 'Iniciar sesión');
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('Escribe tu contraseña.'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.byTooltip('Mostrar contraseña'));
    await tester.pump();
    expect(find.byTooltip('Ocultar contraseña'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Las etiquetas de Material salen en español de México', (
    tester,
  ) async {
    await tester.pumpWidget(const OviApp());
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(Scaffold));
    expect(Localizations.localeOf(context), oviLocale);
    expect(
      MaterialLocalizations.of(context).tabLabel(tabIndex: 1, tabCount: 2),
      'Pestaña 1 de 2',
    );
  });

  testWidgets('El acceso permite desplazarse con texto grande', (tester) async {
    tester.view.physicalSize = const Size(320, 520);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(const OviApp());
    await tester.pumpAndSettle();
    final action = find.widgetWithText(FilledButton, 'Iniciar sesión');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
