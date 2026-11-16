import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/app.dart';

void main() {
  testWidgets('La aplicación inicia en la pantalla de bienvenida', (
    tester,
  ) async {
    await tester.pumpWidget(const OviApp());

    expect(find.text('OviApp'), findsOneWidget);
    expect(
      find.text('El trabajo de tu rancho, en un solo lugar.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
