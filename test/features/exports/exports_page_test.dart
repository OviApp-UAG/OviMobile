import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/exports/export_models.dart';
import 'package:ovimobile/features/exports/exports_page.dart';
import 'package:ovimobile/features/exports/export_share.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

class _ShareRecorder implements ExportSharePort {
  GeneratedExport? shared;
  @override
  Future<void> share(GeneratedExport file) async {
    shared = file;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('explica un error de exportación sin mostrar detalles internos', (
    tester,
  ) async {
    final session = SessionController()
      ..establish(
        account: const Account(id: 'acct', name: 'Productora'),
        memberships: [
          RanchMembership(
            ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
            profile: 'OWNER',
            permissions: {'data.export'},
            status: MembershipStatus.active,
          ),
        ],
      );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SessionScope(
          controller: session,
          child: ExportsPage(
            createOnline: () async => throw Exception('detalle-interno'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('create-online-export')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Comprueba tu conexión'), findsOneWidget);
    expect(find.textContaining('detalle-interno'), findsNothing);
  });

  testWidgets(
    'solo comparte tras una acción explícita y el archivo no filtra secretos',
    (tester) async {
      final session = SessionController()
        ..establish(
          account: const Account(id: 'acct', name: 'Productora'),
          memberships: [
            RanchMembership(
              ranch: const Ranch(id: 'ranch-a', name: 'Rancho A'),
              profile: 'WORKER',
              permissions: {'data.export', 'animals.view'},
              status: MembershipStatus.active,
            ),
          ],
        );
      final share = _ShareRecorder();
      final file = GeneratedExport(
        fileName: 'ovios.xlsx',
        bytes: [0x50, 0x4b, 0x03, 0x04, ...'animal'.codeUnits],
        cutAt: DateTime.utc(2026),
        offline: true,
        ranchName: 'Rancho A',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SessionScope(
            controller: session,
            child: ExportsPage(
              sharePort: share,
              createOffline: () async => file,
            ),
          ),
        ),
      );
      expect(share.shared, isNull);
      await tester.tap(find.byKey(const Key('create-offline-export')));
      await tester.pumpAndSettle();
      expect(find.text('Copia local no actualizada'), findsOneWidget);
      expect(share.shared, isNull);
      await tester.tap(find.byKey(const Key('share-export')));
      await tester.pumpAndSettle();
      expect(share.shared, same(file));
      session.dispose();
    },
  );
}
