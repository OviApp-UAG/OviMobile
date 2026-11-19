enum ContactChannel { email, phone }

enum AccessResult { preview, invalidCredentials, unavailable }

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
  Future<bool> sendCode(ContactChannel channel, String contact);

  Future<bool> verifyCode(ContactChannel channel, String contact, String code);
}
