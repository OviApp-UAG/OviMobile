import 'package:material_ui/material_ui.dart';

import '../pages/account_ranch_page.dart';
import 'context_bar.dart';

/// Área de cuenta en línea para una sesión sin ningún vínculo activo.
///
/// RF-02: una cuenta activa puede crear un rancho independiente, también
/// cuando todavía no participa en ninguno. Esta estructura solo contiene
/// «Cuenta y rancho»: la cuenta en uso, el alta de un rancho y el aviso de un
/// alta pendiente de esa misma cuenta.
///
/// No es el área operativa: no tiene «Inicio» ni otros destinos, no abre el
/// almacenamiento local y queda fuera de la puerta de protección de sesión,
/// porque una cuenta sin vínculos no tiene rancho, autorización offline ni
/// expediente que mostrar. En cuanto la cuenta tiene un vínculo, la
/// aplicación deja de mostrarla y aplica la puerta de siempre.
class AccountOnlyShell extends StatelessWidget {
  const AccountOnlyShell({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('OviApp')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ContextBar(),
                Expanded(child: AccountRanchPage()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
