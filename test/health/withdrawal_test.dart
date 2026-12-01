import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/health/withdrawal.dart';

void main() {
  group('parseWithdrawal', () {
    test('lee carne y leche con fin y última aplicación', () {
      final items = parseWithdrawal({
        'CARNE': {
          'estado': 'ACTIVE',
          'fin': '2026-12-01',
          'ultima_aplicacion': '2026-11-01',
        },
        'LECHE': {'estado': 'NOT_VERIFIED'},
      });
      expect(items[0].status, WithdrawalStatus.active);
      expect(items[0].endDate, DateTime(2026, 12, 1));
      expect(withdrawalText(items[0]), 'Retiro vigente hasta 2026-12-01');
      expect(withdrawalText(items[1]), contains('Retiro no verificado'));
    });

    test('estado ausente o desconocido no se vuelve concluido ni cero', () {
      final items = parseWithdrawal({
        'CARNE': {'estado': 'ALGO_NUEVO'},
      });
      expect(items[0].status, WithdrawalStatus.notVerified);
      expect(items[1].status, WithdrawalStatus.notVerified);
    });
  });

  testWidgets('la tarjeta nunca dice apto y explica quién verifica', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOviTheme(),
        home: Scaffold(
          body: WithdrawalCard(
            items: parseWithdrawal({
              'CARNE': {'estado': 'ENDED', 'fin': '2026-10-01'},
              'LECHE': {'estado': 'NO_RECORD'},
            }),
          ),
        ),
      ),
    );
    expect(
      find.textContaining('Carne: Retiro concluido el 2026-10-01'),
      findsOneWidget,
    );
    expect(find.textContaining('Leche: Sin retiro registrado'), findsOneWidget);
    expect(
      find.textContaining('no indica que el animal sea apto'),
      findsOneWidget,
    );
  });

  group('MovementAlertsSheet', () {
    const alerts = [
      MovementAlert(
        id: 'A1:CARNE',
        version: 1,
        message: 'Retiro de carne vigente hasta 2026-12-01.',
      ),
      MovementAlert(
        id: 'A1:LECHE',
        version: 1,
        message: 'Retiro de leche no verificado.',
      ),
    ];

    Future<List<AlertAcknowledgement?>> pumpSheet(WidgetTester tester) async {
      final results = <AlertAcknowledgement?>[];
      await tester.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildOviTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async =>
                      results.add(await showMovementAlerts(context, alerts)),
                  child: const Text('Vender'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Vender'));
      await tester.pumpAndSettle();
      return results;
    }

    testWidgets('exige reconocer todos los avisos y un motivo', (tester) async {
      final results = await pumpSheet(tester);
      final confirm = find.widgetWithText(
        FilledButton,
        'Reconocer y continuar',
      );
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

      await tester.tap(find.text('Retiro de carne vigente hasta 2026-12-01.'));
      await tester.enterText(find.byType(TextField), 'Venta pactada');
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

      await tester.tap(find.text('Retiro de leche no verificado.'));
      await tester.pump();
      expect(
        find.textContaining('no es una autorización sanitaria'),
        findsOneWidget,
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();

      expect(results.single!.toJson(), {
        'alertas_reconocidas': [
          {'alerta_id': 'A1:CARNE', 'version': 1},
          {'alerta_id': 'A1:LECHE', 'version': 1},
        ],
        'motivo': 'Venta pactada',
      });
    });

    testWidgets('cancelar no devuelve reconocimiento', (tester) async {
      final results = await pumpSheet(tester);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(results.single, isNull);
    });
  });
}
