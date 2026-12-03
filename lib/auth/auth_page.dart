import 'package:flutter/services.dart' show AutofillHints, TextInput;
import 'package:material_ui/material_ui.dart';

import 'auth_services.dart';
import 'verification_page.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({
    super.key,
    required this.register,
    required AccessService this.access,
    required ContactVerificationService this.verification,
    this.onRecoverAccount,
  });

  const AuthPage.signIn({super.key, this.access})
    : register = false,
      verification = null,
      onRecoverAccount = null;

  const AuthPage.registerAccount({super.key, this.access})
    : register = true,
      verification = null,
      onRecoverAccount = null;

  final bool register;
  final AccessService? access;
  final ContactVerificationService? verification;
  final VoidCallback? onRecoverAccount;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _identifier = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _hidePassword = true;
  bool _loading = false;
  String? _message;
  bool _acceptedNotice = false;
  bool _registered = false;
  bool _uncertainRegistration = false;

  RegistrationNoticeProvider? get _notice => switch (widget.access) {
    final RegistrationNoticeProvider notice => notice,
    _ => null,
  };

  @override
  void dispose() {
    _name.dispose();
    _identifier.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final access = widget.access;
    if (access == null) {
      setState(() {
        _message = widget.register
            ? 'El registro todavía no está disponible. Tu cuenta no se ha creado.'
            : 'El inicio de sesión todavía no está disponible.';
      });
      return;
    }
    final identifier = _identifier.text.trim();
    final phone = _phone.text.trim();
    setState(() {
      _loading = true;
      _message = null;
    });

    AccessResult result;
    try {
      result = widget.register
          ? await access.register(
              name: _name.text.trim(),
              email: identifier,
              phone: phone,
              password: _password.text,
              acceptedNoticeVersion: _acceptedNotice
                  ? _notice?.noticeVersion
                  : null,
            )
          : await access.signIn(
              identifier: identifier,
              password: _password.text,
            );
    } on Exception {
      result = AccessResult.unavailable;
    }

    if (!mounted) return;
    setState(() {
      _loading = false;
      _registered = result == AccessResult.registered;
      _uncertainRegistration = result == AccessResult.registrationUnknown;
      _message = switch (result) {
        AccessResult.authenticated => null,
        AccessResult.registered => null,
        AccessResult.registrationRejected => 'No pudimos crear la cuenta. Revisa los datos, usa una contraseña difícil de adivinar y comprueba el aviso vigente.',
        AccessResult.registrationUnknown => 'No pudimos confirmar si se creó la cuenta. Intenta iniciar sesión con los datos que usaste antes de registrarte otra vez.',
        AccessResult.additionalAuthentication =>
          'Tu cuenta requiere una verificación adicional para iniciar sesión.',
        AccessResult.institutionalAccount =>
          'Esta cuenta tiene acceso institucional. Usa el portal de OviApp.',
        AccessResult.invalidCredentials =>
          'Revisa los datos que ingresaste y vuelve a intentarlo.',
        AccessResult.unavailable =>
          'No pudimos completar la solicitud. Revisa tu conexión y reintenta.',
        AccessResult.preview =>
          widget.register
              ? null
              : 'Prueba completada. No se inició una sesión.',
      };
    });

    if (result == AccessResult.registered ||
        result == AccessResult.registrationUnknown ||
        result == AccessResult.preview ||
        result == AccessResult.authenticated) {
      TextInput.finishAutofillContext(shouldSave: false);
      _password.clear();
    }
    final verification = widget.verification;
    if (result == AccessResult.preview &&
        widget.register &&
        verification != null) {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => VerificationPage(
            email: identifier,
            phone: phone,
            service: verification,
          ),
        ),
      );
    }
  }

  String? _emailError(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return 'Escribe tu correo electrónico.';
    if (email.runes.length > 254) return 'Usa hasta 254 caracteres.';
    if (!_emailFormat.hasMatch(email)) {
      return 'Escribe un correo electrónico válido.';
    }
    return null;
  }

  static final _emailFormat = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  static final _phoneFormat = RegExp(r'^\+[1-9][0-9]{1,14}$');

  String? _identifierError(String? value) {
    final identifier = value?.trim() ?? '';
    if (identifier.isEmpty) return 'Escribe tu teléfono o correo electrónico.';
    if (identifier.runes.length > 254) return 'Usa hasta 254 caracteres.';
    if (_emailFormat.hasMatch(identifier) ||
        _phoneFormat.hasMatch(identifier)) {
      return null;
    }
    return 'Escribe un correo válido o un teléfono con + y código de país.';
  }

  String? _passwordError(String? value) {
    final password = value ?? '';
    if (password.isEmpty) return 'Escribe tu contraseña.';
    if (widget.register &&
        (password.runes.length < 15 || password.runes.length > 128)) {
      return 'Usa entre 15 y 128 caracteres.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final available = widget.access != null;
    return Scaffold(
      appBar: widget.register ? AppBar(title: const Text('Registro')) : null,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (viewport.maxHeight - 48).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
              child: Align(
                alignment: widget.register
                    ? Alignment.topCenter
                    : Alignment.center,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Material(
                    color: colors.surface,
                    shape: RoundedRectangleBorder(
                      side: BorderSide(color: colors.outlineVariant),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: _buildForm(context, available: available),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context, {required bool available}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final notice = _notice;
    final missingNotice =
        notice != null &&
        (notice.noticeVersion.trim().isEmpty ||
            notice.noticeText.trim().isEmpty ||
            notice.noticeVersion.length > 32);
    if (widget.register &&
        (_registered ||
            _uncertainRegistration ||
            missingNotice ||
            !available)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              _registered ? 'Cuenta creada' : 'Crea tu cuenta',
              style: theme.textTheme.headlineSmall,
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _registered
                  ? 'Inicia sesión con tu teléfono o correo y la contraseña que elegiste.'
                  : _message ??
                        (missingNotice
                            ? 'El registro estará disponible cuando se publique el aviso de privacidad para esta aplicación.'
                            : 'El registro necesita una conexión configurada con OviApp.'),
              style: theme.textTheme.bodyLarge,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('Volver al inicio de sesión'),
          ),
        ],
      );
    }
    return Form(
      key: _form,
      child: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    'assets/ovi_logo.png',
                    width: 56,
                    height: 56,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'OviApp',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text(
                widget.register ? 'Crea tu cuenta' : 'Inicio de sesión',
                style: theme.textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 20),
            if (widget.register) ...[
              TextFormField(
                controller: _name,
                autofillHints: available ? const [AutofillHints.name] : null,
                enabled: !_loading,
                decoration: const InputDecoration(labelText: 'Nombre'),
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                validator: (value) {
                  final length = (value ?? '').trim().runes.length;
                  if (length == 0) return 'Escribe tu nombre.';
                  if (length < 2 || length > 120) {
                    return 'Usa entre 2 y 120 caracteres.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _identifier,
              autofillHints: !available
                  ? null
                  : widget.register
                  ? const [AutofillHints.email]
                  : const [AutofillHints.username],
              enabled: !_loading,
              decoration: InputDecoration(
                labelText: widget.register
                    ? 'Correo electrónico'
                    : 'Teléfono o correo electrónico',
                helperText: widget.register
                    ? null
                    : 'Para teléfono, incluye + y código de país.',
              ),
              keyboardType: widget.register
                  ? TextInputType.emailAddress
                  : TextInputType.text,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              validator: widget.register ? _emailError : _identifierError,
            ),
            if (widget.register) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                autofillHints: available
                    ? const [AutofillHints.telephoneNumber]
                    : null,
                enabled: !_loading,
                decoration: const InputDecoration(
                  labelText: 'Teléfono',
                  helperText: 'Incluye + y código de país, sin espacios.',
                ),
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                validator: (value) {
                  final phone = (value ?? '').trim();
                  if (phone.isEmpty) return 'Escribe tu teléfono.';
                  if (!_phoneFormat.hasMatch(phone)) {
                    return 'Usa + y hasta 15 dígitos, con código de país.';
                  }
                  return null;
                },
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              autofillHints: !available
                  ? null
                  : widget.register
                  ? const [AutofillHints.newPassword]
                  : const [AutofillHints.password],
              enabled: !_loading,
              decoration: InputDecoration(
                labelText: 'Contraseña',
                helperText: widget.register
                    ? 'Usa entre 15 y 128 caracteres.'
                    : null,
                suffixIcon: IconButton(
                  tooltip: _hidePassword
                      ? 'Mostrar contraseña'
                      : 'Ocultar contraseña',
                  onPressed: () =>
                      setState(() => _hidePassword = !_hidePassword),
                  icon: Icon(
                    _hidePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
              obscureText: _hidePassword,
              autocorrect: false,
              enableSuggestions: false,
              validator: _passwordError,
              onFieldSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 24),
            if (widget.register && notice != null) ...[
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Leer el aviso de privacidad'),
                children: [SelectableText(notice.noticeText)],
              ),
              FormField<bool>(
                initialValue: false,
                validator: (value) => value == true
                    ? null
                    : 'Acepta el aviso para crear tu cuenta.',
                builder: (field) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _acceptedNotice,
                      title: const Text('Leí y acepto el aviso de privacidad'),
                      onChanged: _loading
                          ? null
                          : (value) {
                              setState(() => _acceptedNotice = value == true);
                              field.didChange(value == true);
                            },
                    ),
                    if (field.hasError)
                      Text(
                        field.errorText!,
                        style: TextStyle(color: colors.error),
                      ),
                  ],
                ),
              ),
            ],
            if (_loading) const LinearProgressIndicator(),
            if (_message case final message?) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.error,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton(
              onPressed: _loading ? null : _submit,
              child: Text(widget.register ? 'Continuar' : 'Iniciar sesión'),
            ),
            if (!widget.register &&
                (widget.verification == null || !available)) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          AuthPage.registerAccount(access: widget.access),
                    ),
                  );
                },
                child: const Text('Registrarme'),
              ),
            ],
            if (!widget.register && widget.onRecoverAccount != null)
              TextButton(
                onPressed: _loading ? null : widget.onRecoverAccount,
                child: const Text('Recuperar cuenta'),
              ),
          ],
        ),
      ),
    );
  }
}
