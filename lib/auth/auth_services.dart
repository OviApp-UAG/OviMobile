enum ContactChannel { email, phone }

enum AccessResult {
  preview,
  authenticated,
  additionalAuthentication,
  institutionalAccount,
  invalidCredentials,
  unavailable,
}

enum VerificationSendResult { sent, unavailable }

enum VerificationResult { verified, invalidCode, unavailable }

abstract interface class AccessService {
  Future<AccessResult> signIn({
    required String identifier,
    required String password,
  });

  Future<AccessResult> register({
    required String name,
    required String email,
    required String phone,
    required String password,
  });
}

abstract interface class ContactVerificationService {
  Future<VerificationSendResult> sendCode(
    ContactChannel channel,
    String contact,
  );

  Future<VerificationResult> verifyCode(
    ContactChannel channel,
    String contact,
    String code,
  );
}
