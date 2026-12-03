import 'auth_services.dart';

class PreviewAuthServices implements AccessService, ContactVerificationService {
  const PreviewAuthServices();

  static const _delay = Duration(milliseconds: 400);

  @override
  Future<AccessResult> signIn({
    required String identifier,
    required String password,
  }) => Future.delayed(_delay, () => AccessResult.preview);

  @override
  Future<AccessResult> register({
    required String name,
    required String email,
    required String phone,
    required String password,
    String? acceptedNoticeVersion,
  }) => Future.delayed(_delay, () => AccessResult.preview);

  @override
  Future<VerificationSendResult> sendCode(
    ContactChannel channel,
    String contact,
  ) => Future.delayed(_delay, () => VerificationSendResult.sent);

  @override
  Future<VerificationResult> verifyCode(
    ContactChannel channel,
    String contact,
    String code,
  ) => Future.delayed(
    _delay,
    () => code == '123456'
        ? VerificationResult.verified
        : VerificationResult.invalidCode,
  );
}
