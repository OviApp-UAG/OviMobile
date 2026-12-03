import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import '../ui/status_views.dart';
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
      appBar: AppBar(title: const Text('Tu cuenta')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeading('Confirma tus datos de contacto', large: true),
              const SizedBox(height: 16),
              if (email case final email?)
                _ContactForm(
                  channel: ContactChannel.email,
                  contact: email,
                  service: service,
                  onVerified: onVerified,
                ),
              if (email != null && phone != null) ...[
                const SizedBox(height: 16),
                const Divider(height: 1),
                const SizedBox(height: 16),
              ],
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
    final colors = Theme.of(context).colorScheme;
    final label = widget.channel == ContactChannel.email
        ? 'Correo'
        : 'Teléfono';
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              widget.channel == ContactChannel.email
                  ? Icons.mail_outline
                  : Icons.phone_outlined,
              color: colors.primary,
            ),
            title: Text(label),
            subtitle: Text(widget.contact),
          ),
          if (_verified) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: Icon(Icons.check_circle, color: colors.primary),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Verificado')),
                ],
              ),
            ),
          ],
          if (_sent && !_verified) ...[
            const SizedBox(height: 8),
            TextFormField(
              controller: _code,
              enabled: !_loading,
              decoration: InputDecoration(
                labelText: 'Código de ${label.toLowerCase()}',
              ),
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _verify(),
              validator: (value) =>
                  value!.trim().isEmpty ? 'Escribe el código.' : null,
            ),
          ],
          if (_loading) const LinearProgressIndicator(),
          if (_message case final message?) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(message)),
          ],
          if (!_verified) ...[
            const SizedBox(height: 8),
            if (_sent) ...[
              FilledButton(
                onPressed: _loading ? null : _verify,
                child: Text('Verificar ${label.toLowerCase()}'),
              ),
              TextButton(
                onPressed: _loading ? null : _send,
                child: Text(_sendFailed ? 'Reintentar envío' : 'Reenviar código'),
              ),
            ] else
              OutlinedButton.icon(
                onPressed: _loading ? null : _send,
                icon: const Icon(Icons.send_outlined),
                label: Text(_sendFailed ? 'Reintentar envío' : 'Solicitar código'),
              ),
          ],
        ],
      ),
    );
  }
}
