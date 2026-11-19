import 'package:material_ui/material_ui.dart';

import 'auth_services.dart';

class VerificationPage extends StatelessWidget {
  const VerificationPage({
    super.key,
    required this.email,
    required this.phone,
    required this.service,
  });

  final String email;
  final String phone;
  final ContactVerificationService service;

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
              const Text(
                'Simulación. No se envían mensajes. Consulta el código de prueba en el README.',
              ),
              const SizedBox(height: 16),
              _ContactForm(
                channel: ContactChannel.email,
                contact: email,
                service: service,
              ),
              const SizedBox(height: 24),
              _ContactForm(
                channel: ContactChannel.phone,
                contact: phone,
                service: service,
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
  });

  final ContactChannel channel;
  final String contact;
  final ContactVerificationService service;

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
          ? 'Código de prueba disponible.'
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
            child: Text(
              _verified
                  ? 'Verificado en la simulación'
                  : 'Pendiente de verificar',
            ),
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
