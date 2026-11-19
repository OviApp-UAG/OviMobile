import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/auth/account_security_services.dart';
import 'package:ovimobile/auth/auth_services.dart';
import 'package:ovimobile/auth/preview_account_security_services.dart';

typedef Preview = PreviewAccountSecurityServices;

void main() {
  late DateTime now;
  late Preview service;
  late Map<SecurityChallenge, String> evidence;

  setUp(() {
    now = DateTime.utc(2026, 11, 19);
    evidence = {};
    service = Preview(
      now: () => now,
      delay: Duration.zero,
      onEvidence: (_, challenge, code) => evidence[challenge] = code,
    );
  });

  Future<SecurityChallenge> recovery([
    String identifier = Preview.exampleEmail,
  ]) async =>
      (await service.requestRecovery(identifier) as ChallengePending).challenge;

  Future<SecurityOutcome> complete(
    SecurityChallenge challenge, {
    String? code,
    String password = 'nueva frase ficticia',
  }) => service.completeRecovery(
    challenge: challenge,
    code: code ?? evidence[challenge]!,
    newPassword: password,
  );

  Future<SecurityOutcome> reauthenticate() => service.reauthenticate(
    Preview.examplePassword,
    Preview.exampleSecondFactor,
  );

  Future<ChallengeResult> change() => service.requestContactChange(
    ContactChannel.email,
    'nuevo@example.invalid',
  );

  test('Public requests and failed attempts match, evidence goes only to the fixture', () async {
    final issuedAt = now;
    final known = await recovery();
    expect(await complete(known, code: 'publico'), SecurityOutcome.rejected);
    final previousCode = evidence[known]!;
    now = now.add(const Duration(minutes: 1));
    final unknown = await recovery('otro@example.invalid');
    expect(
      known.expiresAt.difference(issuedAt),
      unknown.expiresAt.difference(now),
    );
    expect(evidence.containsKey(unknown), isFalse);
    expect(await complete(unknown, code: 'publico'), SecurityOutcome.rejected);
    expect(
      await complete(unknown, code: previousCode),
      SecurityOutcome.rejected,
    );
  });

  test('Resend issues a different code, invalidates the previous challenge and is single use', () async {
    final first = await recovery();
    now = now.add(const Duration(minutes: 1));
    final next = await recovery();
    expect(evidence[next], isNot(evidence[first]));
    expect(await complete(first), SecurityOutcome.invalidated);
    expect(
      await complete(next, code: evidence[first]),
      SecurityOutcome.rejected,
    );
    expect(await complete(next), SecurityOutcome.confirmed);
    expect(await complete(next), SecurityOutcome.invalidated);
  });

  test('Recovery expires at ten minutes', () async {
    final challenge = await recovery();
    now = now.add(const Duration(minutes: 10));
    expect(await complete(challenge), SecurityOutcome.expired);
  });

  test('Recovery cannot reset attempts immediately or exceed five requests per hour', () async {
    final first = await recovery();
    for (var i = 0; i < 4; i++) {
      expect(
        await complete(first, code: 'incorrecto'),
        SecurityOutcome.rejected,
      );
    }
    expect(
      await complete(first, code: 'incorrecto'),
      SecurityOutcome.exhausted,
    );
    expect(await complete(first), SecurityOutcome.exhausted);
    expect(
      await service.requestRecovery('otro@example.invalid'),
      isA<ChallengeThrottled>(),
    );
    for (var i = 0; i < 4; i++) {
      now = now.add(const Duration(minutes: 1));
      await recovery();
    }
    now = now.add(const Duration(minutes: 1));
    expect(
      await service.requestRecovery(Preview.exampleEmail),
      isA<ChallengeThrottled>(),
    );
    now = now.add(const Duration(minutes: 55));
    expect(
      await service.requestRecovery(Preview.exampleEmail),
      isA<ChallengePending>(),
    );
  });

  for (final length in [0, 14, 15, 128, 129]) {
    test(
      'Recovery validates a password of length $length in the service',
      () async {
        final challenge = await recovery();
        expect(
          await complete(challenge, password: 'a' * length),
          length >= 15 && length <= 128
              ? SecurityOutcome.confirmed
              : SecurityOutcome.rejected,
        );
      },
    );
  }

  test(
    'Contact requires fresh reauthentication and separate evidence',
    () async {
      expect(await change(), isA<ChallengeReauthenticationRequired>());
      expect(
        await service.reauthenticate(Preview.examplePassword, 'incorrecto'),
        SecurityOutcome.rejected,
      );
      expect(await reauthenticate(), SecurityOutcome.confirmed);
      final contact = (await change() as ChallengePending).challenge;
      final recoveryChallenge = await recovery();
      expect(
        await service.confirmContactChange(
          recoveryChallenge,
          evidence[recoveryChallenge]!,
        ),
        SecurityOutcome.invalidated,
      );
      expect(
        await complete(recoveryChallenge, code: evidence[contact]),
        SecurityOutcome.rejected,
      );
      expect(await complete(contact), SecurityOutcome.invalidated);
      expect(
        await service.confirmContactChange(contact, evidence[contact]!),
        SecurityOutcome.confirmed,
      );
      expect(
        await service.confirmContactChange(contact, evidence[contact]!),
        SecurityOutcome.invalidated,
      );
      final next = (await change() as ChallengePending).challenge;
      now = now.add(const Duration(minutes: 5));
      expect(
        await service.confirmContactChange(next, evidence[next]!),
        SecurityOutcome.reauthenticationRequired,
      );
    },
  );

  test('Contact blocks exhausted attempts and invalidates a challenge on reauthentication', () async {
    await reauthenticate();
    final contact = (await change() as ChallengePending).challenge;
    for (var i = 0; i < 4; i++) {
      expect(
        await service.confirmContactChange(contact, 'incorrecto'),
        SecurityOutcome.rejected,
      );
    }
    expect(
      await service.confirmContactChange(contact, 'incorrecto'),
      SecurityOutcome.exhausted,
    );
    expect(
      await service.confirmContactChange(contact, evidence[contact]!),
      SecurityOutcome.exhausted,
    );
    await reauthenticate();
    final next = (await change() as ChallengePending).challenge;
    expect(
      await service.confirmContactChange(contact, evidence[contact]!),
      SecurityOutcome.invalidated,
    );
    expect(
      await service.confirmContactChange(next, evidence[contact]!),
      SecurityOutcome.rejected,
    );
  });
}
