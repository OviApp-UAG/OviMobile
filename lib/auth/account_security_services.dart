import 'auth_services.dart';

enum SecurityOutcome {
  confirmed,
  rejected,
  expired,
  exhausted,
  invalidated,
  reauthenticationRequired,
  unavailable,
}

final class SecurityChallenge {
  const SecurityChallenge({required this.expiresAt});

  final DateTime expiresAt;
}

sealed class ChallengeResult {
  const ChallengeResult();
}

final class ChallengePending extends ChallengeResult {
  const ChallengePending(this.challenge);

  final SecurityChallenge challenge;
}

final class ChallengeUnavailable extends ChallengeResult {
  const ChallengeUnavailable();
}

final class ChallengeThrottled extends ChallengeResult {
  const ChallengeThrottled(this.retryAt);

  final DateTime retryAt;
}

final class ChallengeReauthenticationRequired extends ChallengeResult {
  const ChallengeReauthenticationRequired();
}

abstract interface class AccountRecoveryService {
  Future<ChallengeResult> requestRecovery(String identifier);

  Future<SecurityOutcome> completeRecovery({
    required SecurityChallenge challenge,
    required String code,
    required String newPassword,
  });
}

abstract interface class ContactChangeService {
  Future<SecurityOutcome> reauthenticate(String password, String secondFactor);

  Future<ChallengeResult> requestContactChange(
    ContactChannel channel,
    String newValue,
  );

  Future<SecurityOutcome> confirmContactChange(
    SecurityChallenge challenge,
    String code,
  );
}

bool isSecurityEmail(String value) =>
    value.length <= 254 &&
    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value);

bool isSecurityPhone(String value) =>
    RegExp(r'^\+[1-9][0-9]{1,14}$').hasMatch(value);

String? requiredSecurityValue(String? value) =>
    (value ?? '').trim().isEmpty ? 'Completa este campo.' : null;

String? securityPasswordError(String? value) {
  final length = (value ?? '').runes.length;
  return length < 15 || length > 128 ? 'Usa entre 15 y 128 caracteres.' : null;
}

bool isTerminalSecurityOutcome(SecurityOutcome outcome) => switch (outcome) {
  SecurityOutcome.expired ||
  SecurityOutcome.exhausted ||
  SecurityOutcome.invalidated ||
  SecurityOutcome.reauthenticationRequired => true,
  _ => false,
};

String? securityOutcomeMessage(SecurityOutcome outcome) => switch (outcome) {
  SecurityOutcome.confirmed => null,
  SecurityOutcome.rejected =>
    'No se pudo confirmar. Revisa los datos de ejemplo.',
  SecurityOutcome.expired =>
    'La comprobaci\u00f3n de ejemplo venci\u00f3. Reinicia el flujo.',
  SecurityOutcome.exhausted =>
    'Agotaste los intentos de ejemplo. Reinicia el flujo.',
  SecurityOutcome.invalidated =>
    'El desafío de ejemplo ya no está disponible. Reinicia el flujo.',
  SecurityOutcome.reauthenticationRequired =>
    'Repite la reautenticación de ejemplo para continuar.',
  SecurityOutcome.unavailable =>
    'La demostraci\u00f3n no pudo continuar. Reintenta.',
};
