import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import 'auth_services.dart';
import 'membership_refresh_scope.dart';

class AccountVerificationButton extends StatefulWidget {
  const AccountVerificationButton({super.key, required this.session});

  final ActiveSession session;

  @override
  State<AccountVerificationButton> createState() =>
      _AccountVerificationButtonState();
}

class _AccountVerificationButtonState extends State<AccountVerificationButton> {
  bool _busy = false;
  String? _message;

  @override
  Widget build(BuildContext context) {
    final scope = MembershipRefreshScope.maybeRead(context);
    if (scope == null ||
        scope.loadContacts == null ||
        scope.refreshContacts == null) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _open(scope),
          icon: const Icon(Icons.verified_user_outlined),
          label: const Text('Verificar mis datos de contacto'),
        ),
        if (_message case final message?)
          Semantics(liveRegion: true, child: Text(message)),
      ],
    );
  }

  Future<void> _open(MembershipRefreshScope scope) async {
    final session = widget.session;
    final controller = SessionScope.of(context);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final contacts = await scope.loadContacts!(session);
      if (!mounted || !identical(controller.state, session)) return;
      if (contacts == null) {
        setState(
          () => _message = 'No pudimos consultar tus datos. Revisa tu conexión e inténtalo de nuevo.',
        );
        return;
      }
      var verified = false;
      if (contacts.email != null || contacts.phone != null) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => VerificationPage(
              email: contacts.email,
              phone: contacts.phone,
              service: contacts.service,
              onVerified: () => verified = true,
            ),
          ),
        );
        if (!verified) return;
      }
      if (!identical(controller.state, session)) return;
      final refreshed = await scope.refreshContacts!(session);
      if (mounted && !refreshed && identical(controller.state, session)) {
        setState(
          () => _message = 'No pudimos actualizar tu cuenta. Vuelve a tocar «Verificar mis datos de contacto».',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class VerificationPage extends StatelessWidget {
  const VerificationPage({
    super.key,
    required this.email,
    required this.phone,
    required this.service,
    this.onVerified,
  });

  final String? email;
  final String? phone;
  final ContactVerificationService service;
  final VoidCallback? onVerified;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Verifica tus medios de contacto')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                email != null && phone != null
                    ? 'Solicita un código para verificar tu correo y otro para verificar tu teléfono.'
                    : 'Solicita un código para confirmar tus datos de contacto.',
              ),
              const SizedBox(height: 16),
              if (email case final email?)
                _ContactForm(
                  channel: ContactChannel.email,
                  contact: email,
                  service: service,
                  onVerified: onVerified,
                ),
              if (email != null && phone != null) const SizedBox(height: 24),
              if (phone case final phone?)
                _ContactForm(
                  channel: ContactChannel.phone,
                  contact: phone,
                  service: service,
                  onVerified: onVerified,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ContactForm extends StatefulWidget {
  const _ContactForm({
    required this.channel,
    required this.contact,
    required this.service,
    required this.onVerified,
  });

  final ContactChannel channel;
  final String contact;
  final ContactVerificationService service;
  final VoidCallback? onVerified;

  @override
  State<_ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends State<_ContactForm> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController();
  bool _sent = false;
  bool _verified = false;
  bool _loading = false;
  bool _sendFailed = false;
  String? _message;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final result = await _run(
      () => widget.service.sendCode(widget.channel, widget.contact),
      unavailable: VerificationSendResult.unavailable,
    );
    if (!mounted || result == null) return;
    final sent = result == VerificationSendResult.sent;
    setState(() {
      _sendFailed = !sent;
      if (sent) {
        _sent = true;
        _form.currentState?.reset();
        _code.clear();
      }
      _message = sent
          ? 'Código solicitado. Revisa tu ${widget.channel == ContactChannel.email ? 'correo' : 'teléfono'}.'
          : 'No pudimos solicitar el código. Revisa tu conexión y reintenta.';
    });
  }

  Future<void> _verify() async {
    if (_loading || !_form.currentState!.validate()) return;
    final code = _code.text.trim();
    final result = await _run(
      () => widget.service.verifyCode(widget.channel, widget.contact, code),
      unavailable: VerificationResult.unavailable,
    );
    if (!mounted || result == null) return;
    if (result == VerificationResult.verified) widget.onVerified?.call();
    setState(() {
      _verified = result == VerificationResult.verified;
      if (_verified) _code.clear();
      _message = switch (result) {
        VerificationResult.verified => null,
        VerificationResult.invalidCode =>
          'Revisa el código y reintenta, o solicita uno nuevo.',
        VerificationResult.unavailable => 'No pudimos comprobar el código. Revisa tu conexión y vuelve a verificar.',
      };
    });
  }

  Future<T?> _run<T>(
    Future<T> Function() operation, {
    required T unavailable,
  }) async {
    if (_loading) return null;
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      return await operation();
    } on Exception {
      return unavailable;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.channel == ContactChannel.email
        ? 'Correo'
        : 'Teléfono';
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleMedium),
          Text(widget.contact),
          Semantics(
            liveRegion: true,
            child: Text(_verified ? 'Verificado' : 'Pendiente de verificar'),
          ),
          if (_sent && !_verified)
            TextFormField(
              controller: _code,
              enabled: !_loading,
              decoration: InputDecoration(
                labelText: 'Código de ${label.toLowerCase()}',
              ),
              keyboardType: TextInputType.number,
              validator: (value) =>
                  value!.trim().isEmpty ? 'Escribe el código.' : null,
            ),
          if (_loading) const LinearProgressIndicator(),
          if (_message case final message?)
            Semantics(liveRegion: true, child: Text(message)),
          if (!_verified)
            Wrap(
              spacing: 8,
              children: [
                if (_sent)
                  FilledButton(
                    onPressed: _loading ? null : _verify,
                    child: Text('Verificar ${label.toLowerCase()}'),
                  ),
                TextButton(
                  onPressed: _loading ? null : _send,
                  child: Text(
                    _sendFailed
                        ? 'Reintentar envío'
                        : _sent
                        ? 'Reenviar código'
                        : 'Solicitar código',
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
