import 'package:material_ui/material_ui.dart';

import '../config/api_config.dart';
import 'api_client.dart';
import 'api_result.dart';

/// Estado de la conexión con OviAPI tal como lo muestra la interfaz.
sealed class ConnectionStatus {
  const ConnectionStatus();
}

/// No hay dirección válida del servidor; no se intenta ninguna solicitud.
final class ConnectionNotConfigured extends ConnectionStatus {
  const ConnectionNotConfigured(this.config);

  /// [ApiNotConfigured] o [ApiConfigInvalid].
  final ApiConfig config;
}

/// Todavía no se ha hecho la primera comprobación.
final class ConnectionIdle extends ConnectionStatus {
  const ConnectionIdle();
}

/// Comprobación en curso.
final class ConnectionChecking extends ConnectionStatus {
  const ConnectionChecking();
}

/// El servidor respondió con el contrato esperado.
final class ConnectionAvailable extends ConnectionStatus {
  const ConnectionAvailable({this.requestId});

  final String? requestId;
}

/// La comprobación falló por red, error normalizado o respuesta ajena.
final class ConnectionUnavailable extends ConnectionStatus {
  const ConnectionUnavailable(this.failure);

  final ApiFailure failure;
}

/// Mantiene el estado de disponibilidad de la API.
///
/// La comprobación se ejecuta solo cuando se llama a [check]: una vez al
/// abrir la aplicación y cuando la persona pulsa «Reintentar». No reintenta
/// por su cuenta.
class ConnectionController extends ChangeNotifier {
  /// Controlador para un servidor configurado.
  ConnectionController({required ApiClient this._client})
    : _status = const ConnectionIdle();

  /// Controlador sin servidor: [check] no hace nada.
  ConnectionController.notConfigured(ApiConfig config)
    : _client = null,
      _status = ConnectionNotConfigured(config);

  final ApiClient? _client;
  ConnectionStatus _status;
  bool _disposed = false;

  ConnectionStatus get status => _status;

  /// Comprueba la disponibilidad. Ignora la llamada si ya hay una en curso
  /// o si no hay servidor configurado.
  Future<void> check() async {
    final client = _client;
    if (client == null || _status is ConnectionChecking) {
      return;
    }
    _setStatus(const ConnectionChecking());
    final result = await checkApiAvailability(client);
    _setStatus(switch (result) {
      ApiSuccess(:final requestId) => ConnectionAvailable(requestId: requestId),
      final ApiFailure failure => ConnectionUnavailable(failure),
    });
  }

  void _setStatus(ConnectionStatus status) {
    if (_disposed) {
      return;
    }
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Expone el [ConnectionController] a los widgets descendientes.
class ConnectionScope extends InheritedNotifier<ConnectionController> {
  const ConnectionScope({
    super.key,
    required ConnectionController controller,
    required super.child,
  }) : super(notifier: controller);

  static ConnectionController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ConnectionScope>();
    assert(scope != null, 'No hay un ConnectionScope en el árbol.');
    return scope!.notifier!;
  }

  static ConnectionController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConnectionScope>()?.notifier;
}
