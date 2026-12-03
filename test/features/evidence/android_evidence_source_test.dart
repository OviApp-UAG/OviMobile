import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/evidence/android_evidence_source.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../../support/fixtures.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.oviapp.ovimobile/evidence');
  final messenger = binding.defaultBinaryMessenger;
  late SessionController session;

  final scope = (
    accountId: fakeAccount.id,
    ranchId: ranchOne.id,
    resourceId: 'animal-1',
  );

  setUp(() {
    session = twoRanchSession()..selectRanch(ranchOne.id);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    session.dispose();
  });

  test('returns the selected bytes or null on cancellation', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final source = AndroidEvidenceSource(session: session);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickImage');
      expect(call.arguments, isNull);
      return bytes;
    });
    expect(await source.select(scope), bytes);

    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await source.select(scope), isNull);
  });

  test('rejects a different ranch before opening the picker', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      fail('No picker request is allowed from this ranch');
    });

    final source = AndroidEvidenceSource(session: session);
    session.selectRanch(ranchTwo.id);
    expect(await source.select(scope), isNull);
  });

  test(
    'discards results after a ranch change, even when switched back',
    () async {
      final started = Completer<void>();
      final result = Completer<Uint8List>();
      messenger.setMockMethodCallHandler(channel, (_) {
        started.complete();
        return result.future;
      });

      final source = AndroidEvidenceSource(session: session);
      final selection = source.select(scope);
      await started.future;
      session.selectRanch(ranchTwo.id);
      session.selectRanch(ranchOne.id);
      result.complete(Uint8List.fromList([1]));

      expect(await selection, isNull);
    },
  );

  test('maps the native input size error to the existing message', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'TOO_LARGE');
    });

    final source = AndroidEvidenceSource(session: session);
    await expectLater(
      source.select(scope),
      throwsA(EvidenceProblem.sourceTooLarge),
    );
  });
}
