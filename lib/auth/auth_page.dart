import 'package:flutter/services.dart' show AutofillHints, TextInput;
import 'package:material_ui/material_ui.dart';

import 'auth_services.dart';
import 'verification_page.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({
    super.key,
    required this.register,
    required this.access,
    required this.verification,
    this.onRecoverAccount,
  });

  final bool register;
  final AccessService access;
  final ContactVerificationService verification;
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
  bool _loading = false;
  String? _message;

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
    final identifier = _identifier.text.trim();
    final phone = _phone.text.trim();
    setState(() {
      _loading = true;
      _message = null;
    });

    AccessResult result;
    try {
      result = widget.register
          ? await widget.access.register(
              name: _name.text.trim(),
              email: identifier,
              phone: phone,
              password: _password.text,
            )
          : await widget.access.signIn(
              identifier: identifier,
              password: _password.text,
            );
    } on Exception {
      result = AccessResult.unavailable;
    }

    if (!mounted) return;
    setState(() {
      _loading = false;
      _message = switch (result) {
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

    if (result == AccessResult.preview) {
      TextInput.finishAutofillContext(shouldSave: false);
      _password.clear();
    }
    if (result == AccessResult.preview && widget.register) {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => VerificationPage(
            email: identifier,
            phone: phone,
            service: widget.verification,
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
    final title = widget.register ? 'Registro' : 'Inicio de sesión';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: AutofillGroup(
            onDisposeAction: AutofillContextAction.cancel,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Modo de prueba. Usa datos de ejemplo.'),
                  const SizedBox(height: 16),
                  if (widget.register) ...[
                    TextFormField(
                      controller: _name,
                      autofillHints: const [AutofillHints.name],
                      enabled: !_loading,
                      decoration: const InputDecoration(labelText: 'Nombre'),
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
                    autofillHints: widget.register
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
                    autocorrect: false,
                    validator: widget.register ? _emailError : _identifierError,
                  ),
                  if (widget.register) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _phone,
                      autofillHints: const [AutofillHints.telephoneNumber],
                      enabled: !_loading,
                      decoration: const InputDecoration(
                        labelText: 'Teléfono',
                        helperText: 'Incluye + y código de país, sin espacios.',
                      ),
                      keyboardType: TextInputType.phone,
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
                    autofillHints: widget.register
                        ? const [AutofillHints.newPassword]
                        : const [AutofillHints.password],
                    enabled: !_loading,
                    decoration: const InputDecoration(labelText: 'Contraseña'),
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    validator: _passwordError,
                  ),
                  const SizedBox(height: 24),
                  if (_loading) const LinearProgressIndicator(),
                  if (_message case final message?)
                    Semantics(liveRegion: true, child: Text(message)),
                  FilledButton(
                    onPressed: _loading ? null : _submit,
                    child: Text(
                      widget.register ? 'Continuar' : 'Iniciar sesión',
                    ),
                  ),
                  if (!widget.register && widget.onRecoverAccount != null)
                    TextButton(
                      onPressed: _loading ? null : widget.onRecoverAccount,
                      child: const Text('Recuperar cuenta'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
