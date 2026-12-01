import '../api/api_client.dart';
import '../api/api_result.dart';
import 'session_exit_ports.dart';

/// Ruta del cierre de sesión, relativa a `/api/v1/` (DOC-002 §1.6.3).
const String logoutPath = 'auth/logout/';

/// Revoca la sesión del dispositivo en OviAPI.
///
/// Envía solo la renovación en el cuerpo (`refresh_token`, canal móvil de
/// ADR-004). El cliente recibido no debe llevar `Authorization`: así la
/// credencial de una cuenta nunca viaja junto a la sesión de otra.
final class ApiSessionRevoker implements RemoteSessionRevoker {
  const ApiSessionRevoker(this._client);

  final ApiClient _client;

  @override
  Future<RemoteRevocation> revoke(String refreshToken) async {
    final result = await _client.post(
      logoutPath,
      body: {'refresh_token': refreshToken},
    );
    return switch (result) {
      // DOC-002: 204. Un 2xx fuera de contrato (por ejemplo, la página de un
      // portal cautivo) no llega aquí: es [ApiOutOfContract].
      ApiSuccess() => RemoteRevocation.confirmed,
      // ADR-004: renovación inválida, consumida, vencida o de una sesión ya
      // revocada. Con ella no queda nada que cerrar.
      ApiNormalizedError(statusCode: 401) => RemoteRevocation.notRecognized,
      // Validación o denegación: repetir la misma solicitud no cambia nada.
      ApiNormalizedError(statusCode: 400 || 403) => RemoteRevocation.refused,
      // 404 (ruta ausente en ese despliegue), 408, 429, 5xx…: no dicen nada
      // de la sesión. Se conserva para reintentar.
      ApiNormalizedError() => RemoteRevocation.unreachable,
      // Sin red, tiempo agotado o una respuesta que no es de OviAPI: no se
      // sabe si la sesión se revocó. Se conserva para reintentar.
      ApiTransportError() || ApiOutOfContract() => RemoteRevocation.unreachable,
    };
  }
}
