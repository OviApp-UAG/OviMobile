/// Configuración de la conexión con OviAPI.
///
/// La dirección base se lee al compilar con
/// `--dart-define=OVIAPI_BASE_URL=<url>`. Ese valor queda dentro del binario
/// de la aplicación, por lo que aquí nunca se configuran tokens, claves ni
/// credenciales: solo la dirección pública del servidor.
library;

/// Nombre de la variable de compilación que contiene la dirección base.
const String apiBaseUrlDefine = 'OVIAPI_BASE_URL';

/// Hosts de desarrollo local en los que se admite `http` sin cifrar.
///
/// `10.0.2.2` es la dirección con la que el emulador de Android llega al
/// equipo anfitrión.
const Set<String> localDevelopmentHosts = {
  'localhost',
  '127.0.0.1',
  '10.0.2.2',
};

/// Motivo por el que una dirección configurada no se acepta.
enum ApiConfigProblem {
  /// No es una URL absoluta con esquema y host.
  notAbsolute,

  /// Usa un esquema distinto de `http` o `https`.
  unsupportedScheme,

  /// Usa `http` sin cifrar hacia un host que no es de desarrollo local.
  insecureRemoteHost,

  /// Incluye usuario/contraseña, parámetros de consulta o fragmento.
  unexpectedComponents,
}

/// Resultado de leer la configuración de la API.
sealed class ApiConfig {
  const ApiConfig();

  /// Lee la configuración definida al compilar.
  factory ApiConfig.fromEnvironment() =>
      ApiConfig.parse(const String.fromEnvironment(apiBaseUrlDefine));

  /// Interpreta y valida una dirección base.
  ///
  /// Una cadena vacía produce [ApiNotConfigured]. Una dirección válida se
  /// normaliza para que las rutas relativas se resuelvan bajo `/api/v1/`.
  factory ApiConfig.parse(String raw) {
    final value = raw.trim();
    if (value.isEmpty) {
      return const ApiNotConfigured();
    }

    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return const ApiConfigInvalid(ApiConfigProblem.notAbsolute);
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return const ApiConfigInvalid(ApiConfigProblem.unsupportedScheme);
    }

    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      return const ApiConfigInvalid(ApiConfigProblem.unexpectedComponents);
    }

    final host = uri.host.toLowerCase();
    if (scheme == 'http' && !localDevelopmentHosts.contains(host)) {
      return const ApiConfigInvalid(ApiConfigProblem.insecureRemoteHost);
    }

    return ApiConfigured(_normalize(uri));
  }

  static Uri _normalize(Uri uri) {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final endsWithVersion =
        segments.length >= 2 &&
        segments[segments.length - 2] == 'api' &&
        segments.last == 'v1';
    if (!endsWithVersion) {
      segments.addAll(const ['api', 'v1']);
    }
    return Uri(
      scheme: uri.scheme.toLowerCase(),
      host: uri.host.toLowerCase(),
      port: uri.hasPort ? uri.port : null,
      path: '/${segments.join('/')}/',
    );
  }
}

/// No se indicó dirección del servidor al compilar.
final class ApiNotConfigured extends ApiConfig {
  const ApiNotConfigured();
}

/// Se indicó una dirección, pero no cumple las reglas de seguridad o formato.
final class ApiConfigInvalid extends ApiConfig {
  const ApiConfigInvalid(this.problem);

  final ApiConfigProblem problem;
}

/// Dirección válida y normalizada, terminada en `/api/v1/`.
final class ApiConfigured extends ApiConfig {
  const ApiConfigured(this.baseUri);

  final Uri baseUri;

  /// Resuelve una ruta relativa a `/api/v1/`, por ejemplo `health/`.
  ///
  /// Las rutas absolutas (que empiezan con `/`), con esquema o con `..` se
  /// rechazan para no salir de la raíz versionada de la API.
  Uri resolve(String relativePath) {
    if (relativePath.startsWith('/') ||
        relativePath.split('/').contains('..') ||
        Uri.parse(relativePath).hasScheme) {
      throw ArgumentError.value(
        relativePath,
        'relativePath',
        'Debe ser relativa a /api/v1/',
      );
    }
    return baseUri.resolve(relativePath);
  }
}
