import '../config/api_config.dart';
import 'api_result.dart';

/// Mensaje para la persona usuaria: qué ocurrió y qué hacer.
///
/// No contiene códigos técnicos ni identificadores. La referencia de soporte
/// se presenta aparte y de forma secundaria.
final class UserMessage {
  const UserMessage({required this.title, required this.action});

  /// Qué ocurrió, en lenguaje llano.
  final String title;

  /// Qué puede hacer la persona.
  final String action;
}

/// Traduce un fallo de la API a un mensaje en español de México.
///
/// Se decide por estado HTTP y código, nunca por el texto de `message`.
/// Los códigos desconocidos reciben un mensaje general.
UserMessage describeApiFailure(ApiFailure failure) {
  return switch (failure) {
    ApiTransportError(problem: ApiTransportProblem.noConnection) =>
      const UserMessage(
        title: 'No fue posible comunicarse con el servidor de OviApp.',
        action:
            'Revisa que el teléfono tenga conexión a internet e intenta de '
            'nuevo.',
      ),
    ApiTransportError(problem: ApiTransportProblem.timeout) =>
      const UserMessage(
        title: 'El servidor de OviApp tardó demasiado en responder.',
        action: 'Intenta de nuevo en unos minutos.',
      ),
    ApiOutOfContract() => const UserMessage(
      title: 'El servidor respondió de una forma que esta versión no reconoce.',
      action:
          'Intenta de nuevo más tarde. Si continúa, avisa a soporte: puede '
          'que la aplicación necesite actualizarse.',
    ),
    ApiNormalizedError(:final code) => describeErrorCode(code),
  };
}

/// Mensaje del catálogo para un código de error normalizado de ADR-002.
UserMessage describeErrorCode(String code) {
  return switch (code) {
    'SERVICE_UNAVAILABLE' => const UserMessage(
      title: 'El servidor de OviApp no está disponible por el momento.',
      action: 'Intenta de nuevo en unos minutos.',
    ),
    'RATE_LIMITED' => const UserMessage(
      title: 'Se hicieron demasiadas solicitudes en poco tiempo.',
      action: 'Espera unos minutos antes de intentar de nuevo.',
    ),
    'AUTHENTICATION_REQUIRED' => const UserMessage(
      title: 'Tu acceso ya no es válido.',
      action: 'Vuelve a iniciar sesión para continuar.',
    ),
    'PERMISSION_DENIED' => const UserMessage(
      title: 'No tienes permiso para esta acción en el rancho activo.',
      action: 'Si lo necesitas, pide al dueño del rancho que te lo conceda.',
    ),
    'NOT_FOUND' => const UserMessage(
      title: 'No se encontró la información solicitada.',
      action: 'Revisa que estés en el rancho correcto e intenta de nuevo.',
    ),
    // ADR-005: el mismo identificador de operación ya se había usado con
    // otro contenido. El primer envío se conserva y este no se aplicó.
    'IDEMPOTENCY_CONFLICT' => const UserMessage(
      title: 'Esta operación ya se había enviado antes con otros datos.',
      action:
          'Los datos nuevos no se guardaron. Revisa lo que quedó registrado '
          'del primer envío antes de intentar de nuevo.',
    ),
    // ADR-002: el folio normalizado ya está ocupado en el rancho. No se
    // revela nada de la otra ficha.
    'ANIMAL_FOLIO_CONFLICT' => const UserMessage(
      title: 'Ese folio ya está ocupado en este rancho.',
      action: 'Elige otro folio. El animal no se registró.',
    ),
    _ => const UserMessage(
      title: 'El servidor de OviApp no pudo completar la solicitud.',
      action: 'Intenta de nuevo más tarde. Si continúa, avisa a soporte.',
    ),
  };
}

/// Mensaje cuando la aplicación no tiene una dirección de servidor válida.
UserMessage describeMissingConfig(ApiConfig config) {
  return switch (config) {
    ApiConfigInvalid() => const UserMessage(
      title: 'La dirección del servidor de OviApp no es válida.',
      action:
          'Pide a quien te entregó la aplicación que revise su configuración. '
          'Mientras tanto, las funciones con conexión no están disponibles.',
    ),
    _ => const UserMessage(
      title: 'Esta versión no tiene configurado el servidor de OviApp.',
      action:
          'Pide a quien te entregó la aplicación que la configure. Mientras '
          'tanto, las funciones con conexión no están disponibles.',
    ),
  };
}
