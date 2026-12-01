import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/downloads/download_storage_page.dart';
import 'package:ovimobile/features/downloads/storage_budget.dart';
import 'package:ovimobile/storage/download_repository.dart';

final now = DateTime.utc(2026, 11, 30);

DownloadPackage package(String id, String ranch, {Duration? validity}) =>
    DownloadPackage(
      downloadId: id,
      ranchId: ranch,
      schemaVersion: 1,
      asOf: now,
      offlineExpiresAt: now.add(validity ?? const Duration(hours: 1)),
      manifest: const {'private': 'private-marker'},
      status: DownloadStatus.active,
    );

DownloadReadScope scope(
  Object identity,
  String ranch,
  Future<DownloadPackage?> Function() read,
) => (identity: identity, ranchId: ranch, ranchName: ranch, read: read);

Future<void> mount(
  WidgetTester tester,
  ValueNotifier<DownloadReadScope?> access, {
  FreeSpaceReader? probe,
  DateTime Function()? clock,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: DownloadStoragePanel(
        accessChanges: access,
        readScope: () => access.value,
        readFreeSpace: probe,
        now: clock ?? () => now,
        records: ByteSize.estimated(9),
        photos: ByteSize.estimated(6),
        temporary: ByteSize.measured(0),
      ),
    ),
  );
}

void main() {
  for (final replace in [false, true]) {
    testWidgets(
      'revalida tras ${replace ? 'reemplazo' : 'retiro'} durante medicion',
      (tester) async {
        final probe = Completer<int?>();
        DownloadPackage? active = package('anterior', 'r1');
        final access = ValueNotifier<DownloadReadScope?>(
          scope('a', 'r1', () async => active),
        );
        addTearDown(access.dispose);
        await mount(tester, access, probe: () => probe.future);
        await tester.pump();
        active = replace ? package('nuevo', 'r1') : null;
        probe.complete(17);
        await tester.pump();
        expect(find.text('Paquete anterior'), findsNothing);
        expect(
          find.text(
            replace ? 'Paquete nuevo' : 'Sin copias activas disponibles',
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('muestra metadatos mientras la medicion sigue pendiente', (
    tester,
  ) async {
    final probe = Completer<int?>();
    final access = ValueNotifier<DownloadReadScope?>(
      scope('a', 'r1', () async => package('activo', 'r1')),
    );
    addTearDown(access.dispose);
    await mount(tester, access, probe: () => probe.future);
    await tester.pump();
    expect(find.text('Paquete activo'), findsOneWidget);
    expect(find.text('Capacidad sin confirmar'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final fails in [false, true]) {
    testWidgets('medicion ${fails ? 'fallida' : 'nula'} conserva metadatos', (
      tester,
    ) async {
      final access = ValueNotifier<DownloadReadScope?>(
        scope('a', 'r1', () async => package('activo', 'r1')),
      );
      addTearDown(access.dispose);
      await mount(
        tester,
        access,
        probe: () async {
          if (fails) throw Exception('private-probe');
          return null;
        },
      );
      await tester.pump();
      expect(find.text('Paquete activo'), findsOneWidget);
      expect(find.text('Capacidad sin confirmar'), findsOneWidget);
      expect(find.textContaining('private-probe'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final change in ['cuenta', 'rancho', 'sesion', 'dispose']) {
    testWidgets('descarta medicion fuera de orden tras $change', (
      tester,
    ) async {
      final first = Completer<int?>();
      final second = Completer<int?>();
      final probes = [first, second];
      var calls = 0;
      final access = ValueNotifier<DownloadReadScope?>(
        scope(
          ('account-a', 'session-a'),
          'r1',
          () async => package('anterior', 'r1'),
        ),
      );
      addTearDown(access.dispose);
      await mount(
        tester,
        access,
        probe: () {
          return probes[calls++].future;
        },
      );
      await tester.pump();
      if (change == 'dispose') {
        await tester.pumpWidget(const SizedBox.shrink());
      } else {
        final ranch = change == 'rancho' ? 'r2' : 'r1';
        access.value = scope(
          (
            change == 'cuenta' ? 'account-b' : 'account-a',
            change == 'sesion' ? 'session-b' : 'session-a',
          ),
          ranch,
          () async => package('nuevo', ranch),
        );
        await tester.pump();
        second.complete(17);
        await tester.pump();
        await tester.pump();
        expect(find.textContaining('17 bytes'), findsOneWidget);
      }
      expect(calls, change == 'dispose' ? 1 : 2);
      first.complete(1);
      await tester.pump();
      expect(find.textContaining('1 bytes'), findsNothing);
      expect(find.text('Paquete anterior'), findsNothing);
      if (change != 'dispose') {
        expect(find.textContaining('17 bytes'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'oculta una copia visible cuando vence aunque retroceda el reloj',
    (tester) async {
      var wall = now;
      final access = ValueNotifier<DownloadReadScope?>(
        scope(
          'a',
          'r1',
          () async =>
              package('activo', 'r1', validity: const Duration(seconds: 2)),
        ),
      );
      addTearDown(access.dispose);
      await mount(tester, access, clock: () => wall);
      await tester.pump();
      expect(find.text('Paquete activo'), findsOneWidget);
      wall = now.subtract(const Duration(hours: 1));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Paquete activo'), findsNothing);
    },
  );

  testWidgets(
    'revalida al reanudar tras avance del reloj y no revive tras retroceso',
    (tester) async {
      var wall = now;
      var reads = 0;
      final access = ValueNotifier<DownloadReadScope?>(
        scope('a', 'r1', () async {
          reads++;
          return package('activo', 'r1');
        }),
      );
      addTearDown(access.dispose);
      await mount(tester, access, clock: () => wall);
      await tester.pump();
      expect(find.text('Paquete activo'), findsOneWidget);

      Future<void> resume() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      }

      wall = now.add(const Duration(hours: 2));
      await resume();
      expect(find.text('Paquete activo'), findsNothing);
      wall = now;
      await resume();
      expect(find.text('Paquete activo'), findsNothing);
      expect(reads, 3);
    },
  );

  for (final change in ['cuenta', 'rancho', 'revocacion', 'dispose']) {
    testWidgets('ignora respuesta tardia tras cambio de $change', (
      tester,
    ) async {
      final old = Completer<DownloadPackage?>();
      final access = ValueNotifier<DownloadReadScope?>(
        scope('a', 'r1', () => old.future),
      );
      addTearDown(access.dispose);
      await mount(tester, access);
      expect(find.text('Consultando descargas'), findsOneWidget);
      if (change == 'dispose') {
        await tester.pumpWidget(const SizedBox.shrink());
      } else if (change == 'revocacion') {
        access.value = null;
      } else {
        final ranch = change == 'rancho' ? 'r2' : 'r1';
        access.value = scope(
          change == 'cuenta' ? 'b' : 'a',
          ranch,
          () async => package('nuevo', ranch),
        );
      }
      await tester.pump();
      old.complete(package('anterior', 'r1'));
      await tester.pump();
      expect(find.text('Paquete anterior'), findsNothing);
      expect(find.textContaining('private-marker'), findsNothing);
      if (change == 'cuenta' || change == 'rancho') {
        expect(find.text('Paquete nuevo'), findsOneWidget);
      } else if (change == 'revocacion') {
        expect(find.text('Consulta sin acceso vigente'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'rechaza copias ajenas o vencidas y declara espacio desconocido',
    (tester) async {
      final access = ValueNotifier<DownloadReadScope?>(
        scope('a', 'r1', () async => package('ajeno', 'r2')),
      );
      addTearDown(access.dispose);
      await mount(tester, access);
      await tester.pump();
      expect(find.text('Paquete ajeno'), findsNothing);
      expect(find.text('Capacidad sin confirmar'), findsOneWidget);
      access.value = scope(
        'a',
        'r1',
        () async => package('vencido', 'r1', validity: Duration.zero),
      );
      await tester.pump();
      expect(find.text('Paquete vencido'), findsNothing);
      expect(find.text('Sin copias activas disponibles'), findsOneWidget);
    },
  );

  testWidgets('distingue error y presupuesto superior a la medicion', (
    tester,
  ) async {
    final access = ValueNotifier<DownloadReadScope?>(
      scope('a', 'r1', () async => throw Exception('dato privado')),
    );
    addTearDown(access.dispose);
    await mount(tester, access, probe: () async => 14);
    await tester.pump();
    expect(find.text('No se pudieron consultar las descargas'), findsOneWidget);
    expect(find.textContaining('dato privado'), findsNothing);
    access.value = scope('a', 'r1', () async => null);
    await tester.pump();
    expect(find.text('Espacio insuficiente'), findsOneWidget);
    expect(find.textContaining('14 bytes'), findsOneWidget);
    expect(find.textContaining('estimado: 15 bytes'), findsOneWidget);
  });
}
