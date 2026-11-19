import 'dart:async';

import 'package:flutter/services.dart' show AutofillHints, TextInput;
import 'package:material_ui/material_ui.dart';

import 'account_security_services.dart';

class RecoveryPage extends StatefulWidget {
  const RecoveryPage({super.key, required this.service});

  final AccountRecoveryService service;

  @override
  State<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends State<RecoveryPage> {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _stepFocus = FocusNode();
  Timer? _expiry;
  SecurityChallenge? _challenge;
  String? _message;
  bool _busy = false;
  bool _completed = false;
  bool _confirmationBlocked = false;

  @override
  void dispose() {
    _identifier.dispose();
    _code.dispose();
    _password.dispose();
    _stepFocus.dispose();
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _confirmationBlocked || !_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final challenge = _challenge;
      if (challenge == null) {
        final result = await widget.service.requestRecovery(
          _identifier.text.trim(),
        );
        if (!mounted) return;
        switch (result) {
          case ChallengePending(:final challenge):
            _challenge = challenge;
            _expiry = Timer(challenge.expiresAt.difference(DateTime.now()), () {
              setState(() {
                _confirmationBlocked = true;
                _message = securityOutcomeMessage(SecurityOutcome.expired);
              });
            });
            _focusStep();
          case ChallengeUnavailable():
            _message = securityOutcomeMessage(SecurityOutcome.unavailable);
          case ChallengeThrottled():
            _message = 'Espera antes de solicitar otro código de ejemplo. El límite es un envío por minuto y cinco por hora.';
          case ChallengeReauthenticationRequired():
            _message = securityOutcomeMessage(SecurityOutcome.unavailable);
        }
      } else {
        final result = await widget.service.completeRecovery(
          challenge: challenge,
          code: _code.text.trim(),
          newPassword: _password.text,
        );
        if (!mounted) return;
        if (!_confirmationBlocked || result == SecurityOutcome.confirmed) {
          _message = securityOutcomeMessage(result);
        }
        if (isTerminalSecurityOutcome(result)) {
          _expiry?.cancel();
          _confirmationBlocked = true;
        }
        _completed = result == SecurityOutcome.confirmed;
        if (_completed) {
          _expiry?.cancel();
          TextInput.finishAutofillContext(shouldSave: false);
          _code.clear();
          _password.clear();
          _focusStep();
        }
      }
    } on Exception {
      if (mounted) {
        _message = securityOutcomeMessage(SecurityOutcome.unavailable);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _restart() {
    _expiry?.cancel();
    _code.clear();
    _password.clear();
    setState(() {
      _challenge = null;
      _message = null;
      _confirmationBlocked = false;
    });
    _focusStep();
  }

  void _focusStep() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _stepFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final challenge = _challenge;
    return Scaffold(
      appBar: AppBar(title: const Text('Recuperar cuenta')),
      body: SafeArea(
        child: AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: Form(
            key: _form,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Demostración. Usa datos ficticios. No se envían mensajes.',
                  ),
                  const SizedBox(height: 16),
                  if (_completed) ...[
                    Semantics(
                      liveRegion: true,
                      child: const Text(
                        'Recuperación simulada de la misma cuenta. Vuelve al inicio de sesión.',
                      ),
                    ),
                    FilledButton(
                      focusNode: _stepFocus,
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Volver a inicio de sesión'),
                    ),
                  ] else ...[
                    if (challenge == null)
                      TextFormField(
                        key: const ValueKey('recovery-identifier'),
                        controller: _identifier,
                        focusNode: _stepFocus,
                        enabled: !_busy,
                        decoration: const InputDecoration(
                          labelText: 'Teléfono o correo electrónico',
                        ),
                        validator: (value) {
                          final identifier = value?.trim() ?? '';
                          return isSecurityEmail(identifier) ||
                                  isSecurityPhone(identifier)
                              ? null
                              : 'Escribe un correo válido o un teléfono con + y código de país.';
                        },
                      )
                    else ...[
                      Semantics(
                        liveRegion: true,
                        child: const Text(
                          'Si los datos corresponden a una cuenta elegible, sigue las instrucciones de recuperación.',
                        ),
                      ),
                      TextFormField(
                        key: const ValueKey('recovery-code'),
                        controller: _code,
                        focusNode: _stepFocus,
                        enabled: !_busy && !_confirmationBlocked,
                        keyboardType: TextInputType.number,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Código de verificación',
                        ),
                        validator: requiredSecurityValue,
                      ),
                      TextFormField(
                        key: const ValueKey('recovery-password'),
                        controller: _password,
                        autofillHints: const [AutofillHints.newPassword],
                        enabled: !_busy && !_confirmationBlocked,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Nueva contraseña',
                        ),
                        validator: securityPasswordError,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'En una recuperación real se cierran las sesiones anteriores y se avisa a los canales previos.',
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (_busy) const LinearProgressIndicator(),
                    if (_message case final message?)
                      Semantics(liveRegion: true, child: Text(message)),
                    FilledButton(
                      onPressed: _busy || _confirmationBlocked ? null : _submit,
                      child: Text(
                        challenge == null
                            ? 'Solicitar recuperación'
                            : 'Simular recuperación',
                      ),
                    ),
                    if (challenge != null)
                      TextButton(
                        onPressed: _busy ? null : _restart,
                        child: const Text('Volver a la solicitud'),
                      ),
                    const Text(
                      'Si perdiste acceso a tus medios verificados y a la alternativa de recuperación, soporte debe revisar tu caso. Sin evidencia suficiente, la cuenta permanece protegida. El canal oficial de soporte está pendiente de confirmación.',
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
