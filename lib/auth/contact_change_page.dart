import 'dart:async';

import 'package:flutter/services.dart' show AutofillHints, TextInput;
import 'package:material_ui/material_ui.dart';

import 'account_security_services.dart';
import 'auth_services.dart';

enum _Step { reauthenticate, contact, confirm, completed }

class ContactChangePage extends StatefulWidget {
  const ContactChangePage({super.key, required this.service});

  final ContactChangeService service;

  @override
  State<ContactChangePage> createState() => _ContactChangePageState();
}

class _ContactChangePageState extends State<ContactChangePage> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _factor = TextEditingController();
  final _contact = TextEditingController();
  final _code = TextEditingController();
  final _stepFocus = FocusNode();
  Timer? _expiry;
  _Step _step = _Step.reauthenticate;
  ContactChannel _channel = ContactChannel.phone;
  SecurityChallenge? _challenge;
  String? _message;
  bool _busy = false;
  bool _stepBlocked = false;

  @override
  void dispose() {
    _password.dispose();
    _factor.dispose();
    _contact.dispose();
    _code.dispose();
    _stepFocus.dispose();
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _stepBlocked || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      switch (_step) {
        case _Step.reauthenticate:
          final result = await widget.service.reauthenticate(
            _password.text,
            _factor.text.trim(),
          );
          if (!mounted) return;
          _message = securityOutcomeMessage(result);
          if (result == SecurityOutcome.confirmed) {
            TextInput.finishAutofillContext(shouldSave: false);
            _password.clear();
            _factor.clear();
            _step = _Step.contact;
            _focusStep();
          }
        case _Step.contact:
          final result = await widget.service.requestContactChange(
            _channel,
            _contact.text.trim(),
          );
          if (!mounted) return;
          switch (result) {
            case ChallengePending(:final challenge):
              _challenge = challenge;
              _step = _Step.confirm;
              _expiry = Timer(
                challenge.expiresAt.difference(DateTime.now()),
                () {
                  setState(() {
                    _stepBlocked = true;
                    _message = securityOutcomeMessage(
                      SecurityOutcome.reauthenticationRequired,
                    );
                  });
                },
              );
              _focusStep();
            case ChallengeUnavailable():
              _message = securityOutcomeMessage(SecurityOutcome.unavailable);
            case ChallengeReauthenticationRequired():
              _stepBlocked = true;
              _message = securityOutcomeMessage(
                SecurityOutcome.reauthenticationRequired,
              );
            case ChallengeThrottled():
              _message = 'Espera antes de solicitar otro código de ejemplo.';
          }
        case _Step.confirm:
          final result = await widget.service.confirmContactChange(
            _challenge!,
            _code.text.trim(),
          );
          if (!mounted) return;
          if (!_stepBlocked || result == SecurityOutcome.confirmed) {
            _message = securityOutcomeMessage(result);
          }
          if (isTerminalSecurityOutcome(result)) {
            _expiry?.cancel();
            _stepBlocked = true;
          }
          if (result == SecurityOutcome.confirmed) {
            _expiry?.cancel();
            _code.clear();
            _contact.clear();
            _step = _Step.completed;
            _focusStep();
          }
        case _Step.completed:
          break;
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
    setState(() {
      _challenge = null;
      _message = null;
      _step = _Step.reauthenticate;
      _stepBlocked = false;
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
    final label = _channel == ContactChannel.phone
        ? 'Nuevo teléfono'
        : 'Nuevo correo';
    return Scaffold(
      appBar: AppBar(title: const Text('Cambiar teléfono o correo')),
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
                    'Demostración. Usa datos ficticios. Este recorrido no abre una sesión ni envía mensajes.',
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    liveRegion: true,
                    header: true,
                    child: Text(switch (_step) {
                      _Step.reauthenticate => 'Reautenticación de ejemplo',
                      _Step.contact => 'Elige el nuevo medio de contacto',
                      _Step.confirm => 'Confirma el cambio de contacto',
                      _Step.completed => 'Cambio simulado. La cuenta de ejemplo conserva su identidad.',
                    }),
                  ),
                  ...switch (_step) {
                    _Step.reauthenticate => [
                      const Text(
                        'Reautenticación de ejemplo con contraseña y segundo factor.',
                      ),
                      _field(
                        'contact-password',
                        'Contraseña de ejemplo',
                        _password,
                        focusNode: _stepFocus,
                        autofillHints: const [AutofillHints.password],
                      ),
                      _field(
                        'contact-factor',
                        'Segundo factor de ejemplo',
                        _factor,
                      ),
                    ],
                    _Step.contact => [
                      DropdownButton<ContactChannel>(
                        focusNode: _stepFocus,
                        value: _channel,
                        onChanged: _busy || _stepBlocked
                            ? null
                            : (value) {
                                if (value == null || value == _channel) return;
                                _contact.clear();
                                setState(() => _channel = value);
                              },
                        items: const [
                          DropdownMenuItem(
                            value: ContactChannel.phone,
                            child: Text('Teléfono'),
                          ),
                          DropdownMenuItem(
                            value: ContactChannel.email,
                            child: Text('Correo electrónico'),
                          ),
                        ],
                      ),
                      TextFormField(
                        key: ValueKey(_channel),
                        controller: _contact,
                        enabled: !_busy && !_stepBlocked,
                        keyboardType: _channel == ContactChannel.phone
                            ? TextInputType.phone
                            : TextInputType.emailAddress,
                        autocorrect: false,
                        decoration: InputDecoration(labelText: label),
                        validator: (value) {
                          final contact = value?.trim() ?? '';
                          return switch (_channel) {
                            ContactChannel.phone =>
                              isSecurityPhone(contact)
                                  ? null
                                  : 'Incluye + y código de país.',
                            ContactChannel.email =>
                              isSecurityEmail(contact)
                                  ? null
                                  : 'Escribe un correo válido.',
                          };
                        },
                      ),
                    ],
                    _Step.confirm => [
                      Text(
                        'Confirma ${_contact.text.trim()} con el código de ejemplo.',
                      ),
                      _field(
                        'contact-code',
                        'Código de confirmación',
                        _code,
                        focusNode: _stepFocus,
                        keyboardType: TextInputType.number,
                      ),
                    ],
                    _Step.completed => [
                      FilledButton(
                        focusNode: _stepFocus,
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Volver a la demostración'),
                      ),
                    ],
                  },
                  const SizedBox(height: 12),
                  if (_busy) const LinearProgressIndicator(),
                  if (_message case final message?)
                    Semantics(liveRegion: true, child: Text(message)),
                  if (_step != _Step.completed)
                    FilledButton(
                      onPressed: _busy || _stepBlocked ? null : _submit,
                      child: Text(switch (_step) {
                        _Step.reauthenticate => 'Comprobar reautenticación',
                        _Step.contact => 'Preparar cambio simulado',
                        _Step.confirm => 'Confirmar cambio simulado',
                        _Step.completed => '',
                      }),
                    ),
                  if (_step == _Step.contact || _step == _Step.confirm)
                    TextButton(
                      onPressed: _busy ? null : _restart,
                      child: const Text('Repetir reautenticación'),
                    ),
                  const Text(
                    'Los avisos de cambio y sus efectos sobre las sesiones están pendientes de integración con API-007.',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    FocusNode? focusNode,
    TextInputType? keyboardType,
    Iterable<String>? autofillHints,
  }) => TextFormField(
    key: ValueKey(key),
    controller: controller,
    focusNode: focusNode,
    keyboardType: keyboardType,
    autofillHints: autofillHints,
    enabled: !_busy && !_stepBlocked,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(labelText: label),
    validator: requiredSecurityValue,
  );
}
