import 'dart:math';

import 'account_security_services.dart';
import 'auth_services.dart';

enum PreviewEvidencePurpose { recovery, contactChange }

/// Fictitious evidence for the development operator, outside the public UI.
typedef PreviewEvidenceSink = void Function(
  PreviewEvidencePurpose purpose,
  SecurityChallenge challenge,
  String code,
);

class PreviewAccountSecurityServices
    implements AccountRecoveryService, ContactChangeService {
  PreviewAccountSecurityServices({
    DateTime Function()? now,
    this.onEvidence,
    this.unavailable = false,
    this.delay = const Duration(milliseconds: 300),
  }) : _now = now ?? DateTime.now;

  static const exampleEmail = 'cuenta@example.invalid';
  static const examplePassword = 'frase de acceso ficticia';
  static const exampleSecondFactor = '654321';
  static const _resendInterval = Duration(minutes: 1);
  static const _requestWindow = Duration(hours: 1);

  final DateTime Function() _now;
  final PreviewEvidenceSink? onEvidence;
  final bool unavailable;
  final Duration delay;
  final _random = Random.secure();
  final _issuedCodes = <String>{};
  final _recoveryRequests = <DateTime>[];
  DateTime? _reauthUntil;
  _PreviewChallenge? _recovery;
  _PreviewChallenge? _contact;

  @override
  Future<ChallengeResult> requestRecovery(String identifier) async {
    await Future<void>.delayed(delay);
    if (unavailable) return const ChallengeUnavailable();

    // Shared per development run, independent of the identifier.
    final now = _now();
    _recoveryRequests.removeWhere(
      (request) => !request.add(_requestWindow).isAfter(now),
    );
    if (_recoveryRequests.length >= 5) {
      return ChallengeThrottled(_recoveryRequests.first.add(_requestWindow));
    }
    if (_recoveryRequests.isNotEmpty) {
      final retryAt = _recoveryRequests.last.add(_resendInterval);
      if (retryAt.isAfter(now)) return ChallengeThrottled(retryAt);
    }
    _recoveryRequests.add(now);
    final challenge = _newChallenge(deliverable: identifier == exampleEmail);
    _recovery = challenge;
    if (challenge.deliverable) {
      _publish(PreviewEvidencePurpose.recovery, challenge);
    }
    return ChallengePending(challenge.handle);
  }

  @override
  Future<SecurityOutcome> completeRecovery({
    required SecurityChallenge challenge,
    required String code,
    required String newPassword,
  }) async {
    await Future<void>.delayed(delay);
    if (unavailable) return SecurityOutcome.unavailable;
    if (securityPasswordError(newPassword) != null) {
      return SecurityOutcome.rejected;
    }
    return _confirm(_recovery, challenge, code);
  }

  @override
  Future<SecurityOutcome> reauthenticate(
    String password,
    String secondFactor,
  ) async {
    await Future<void>.delayed(delay);
    if (unavailable) return SecurityOutcome.unavailable;
    _reauthUntil = null;
    _contact = null;
    if (password != examplePassword || secondFactor != exampleSecondFactor) {
      return SecurityOutcome.rejected;
    }
    _reauthUntil = _now().add(const Duration(minutes: 5));
    return SecurityOutcome.confirmed;
  }

  bool get _recent => _reauthUntil?.isAfter(_now()) ?? false;

  @override
  Future<ChallengeResult> requestContactChange(
    ContactChannel channel,
    String newValue,
  ) async {
    await Future<void>.delayed(delay);
    if (unavailable) return const ChallengeUnavailable();
    if (!_recent) return const ChallengeReauthenticationRequired();
    final challenge = _newChallenge(
      deadline: _reauthUntil,
      deliverable: switch (channel) {
        ContactChannel.email => isSecurityEmail(newValue),
        ContactChannel.phone => isSecurityPhone(newValue),
      },
    );
    _contact = challenge;
    if (challenge.deliverable) {
      _publish(PreviewEvidencePurpose.contactChange, challenge);
    }
    return ChallengePending(challenge.handle);
  }

  @override
  Future<SecurityOutcome> confirmContactChange(
    SecurityChallenge challenge,
    String code,
  ) async {
    await Future<void>.delayed(delay);
    if (unavailable) return SecurityOutcome.unavailable;
    if (!_recent) return SecurityOutcome.reauthenticationRequired;
    return _confirm(_contact, challenge, code);
  }

  _PreviewChallenge _newChallenge({
    required bool deliverable,
    DateTime? deadline,
  }) {
    String code;
    do {
      code = _random.nextInt(100000000).toString().padLeft(8, '0');
    } while (!_issuedCodes.add(code));
    final expiresAt = _now().add(const Duration(minutes: 10));
    return _PreviewChallenge(
      SecurityChallenge(
        expiresAt: deadline != null && deadline.isBefore(expiresAt)
            ? deadline
            : expiresAt,
      ),
      code,
      deliverable,
    );
  }

  void _publish(PreviewEvidencePurpose purpose, _PreviewChallenge challenge) {
    onEvidence?.call(purpose, challenge.handle, challenge.code);
  }

  SecurityOutcome _confirm(
    _PreviewChallenge? pending,
    SecurityChallenge handle,
    String code,
  ) {
    if (pending == null || !identical(pending.handle, handle) || pending.used) {
      return SecurityOutcome.invalidated;
    }
    if (!handle.expiresAt.isAfter(_now())) return SecurityOutcome.expired;
    if (pending.attempts >= 5) return SecurityOutcome.exhausted;
    pending.attempts++;
    if (pending.deliverable && code == pending.code) {
      pending.used = true;
      return SecurityOutcome.confirmed;
    }
    return pending.attempts == 5
        ? SecurityOutcome.exhausted
        : SecurityOutcome.rejected;
  }
}

final class _PreviewChallenge {
  _PreviewChallenge(this.handle, this.code, this.deliverable);

  final SecurityChallenge handle;
  final String code;
  final bool deliverable;
  int attempts = 0;
  bool used = false;
}
