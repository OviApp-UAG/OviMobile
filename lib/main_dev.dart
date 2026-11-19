import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'auth/auth_page.dart';
import 'auth/preview_auth_services.dart';

void main() {
  runApp(const OviApp(welcomeActions: _PreviewActions()));
}

class _PreviewActions extends StatelessWidget {
  const _PreviewActions();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Demostración de acceso. Usa datos de ejemplo.'),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => _openAuth(context, register: false),
          child: const Text('Iniciar sesión'),
        ),
        TextButton(
          onPressed: () => _openAuth(context, register: true),
          child: const Text('Registrarme'),
        ),
      ],
    );
  }

  void _openAuth(BuildContext context, {required bool register}) {
    const services = PreviewAuthServices();
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AuthPage(
          register: register,
          access: services,
          verification: services,
        ),
      ),
    );
  }
}
