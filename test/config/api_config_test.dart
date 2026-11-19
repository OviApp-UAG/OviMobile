import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/config/api_config.dart';

void main() {
  ApiConfigured configured(String raw) {
    final config = ApiConfig.parse(raw);
    expect(config, isA<ApiConfigured>(), reason: raw);
    return config as ApiConfigured;
  }

  ApiConfigProblem problem(String raw) {
    final config = ApiConfig.parse(raw);
    expect(config, isA<ApiConfigInvalid>(), reason: raw);
    return (config as ApiConfigInvalid).problem;
  }

  group('ApiConfig', () {
    test('sin valor queda sin configurar', () {
      expect(ApiConfig.parse(''), isA<ApiNotConfigured>());
      expect(ApiConfig.parse('   '), isA<ApiNotConfigured>());
    });

    test('sin --dart-define en pruebas queda sin configurar', () {
      expect(ApiConfig.fromEnvironment(), isA<ApiNotConfigured>());
    });

    test('acepta https y normaliza bajo /api/v1/', () {
      expect(
        configured('https://api.example.test').baseUri.toString(),
        'https://api.example.test/api/v1/',
      );
      expect(
        configured('https://api.example.test/').baseUri.toString(),
        'https://api.example.test/api/v1/',
      );
      expect(
        configured('https://API.example.test/api/v1').baseUri.toString(),
        'https://api.example.test/api/v1/',
      );
      expect(
        configured('https://api.example.test/api/v1/').baseUri.toString(),
        'https://api.example.test/api/v1/',
      );
      expect(
        configured('https://example.test:8443/ovi').baseUri.toString(),
        'https://example.test:8443/ovi/api/v1/',
      );
    });

    test('acepta http solo hacia hosts de desarrollo local', () {
      expect(
        configured('http://10.0.2.2:8000').baseUri.toString(),
        'http://10.0.2.2:8000/api/v1/',
      );
      expect(
        configured('http://localhost:8000').baseUri.toString(),
        'http://localhost:8000/api/v1/',
      );
      expect(
        configured('http://127.0.0.1:8000/api/v1/').baseUri.toString(),
        'http://127.0.0.1:8000/api/v1/',
      );
    });

    test('rechaza http hacia hosts remotos', () {
      expect(
        problem('http://api.example.test'),
        ApiConfigProblem.insecureRemoteHost,
      );
      expect(
        problem('http://192.168.1.20:8000'),
        ApiConfigProblem.insecureRemoteHost,
      );
    });

    test('rechaza direcciones inválidas', () {
      expect(problem('api.example.test'), ApiConfigProblem.notAbsolute);
      expect(problem('/api/v1/'), ApiConfigProblem.notAbsolute);
      expect(problem('https://'), ApiConfigProblem.notAbsolute);
      expect(problem('nota válida'), ApiConfigProblem.notAbsolute);
      expect(
        problem('ftp://api.example.test'),
        ApiConfigProblem.unsupportedScheme,
      );
    });

    test('rechaza credenciales, consulta o fragmento en la URL', () {
      expect(
        problem('https://usuario:clave@api.example.test'),
        ApiConfigProblem.unexpectedComponents,
      );
      expect(
        problem('https://api.example.test/?token=abc'),
        ApiConfigProblem.unexpectedComponents,
      );
      expect(
        problem('https://api.example.test/#x'),
        ApiConfigProblem.unexpectedComponents,
      );
    });

    test('resuelve rutas relativas bajo /api/v1/', () {
      final config = configured('https://api.example.test');
      expect(
        config.resolve('health/').toString(),
        'https://api.example.test/api/v1/health/',
      );
      expect(
        config.resolve('ranches/').toString(),
        'https://api.example.test/api/v1/ranches/',
      );
      expect(() => config.resolve('/health/'), throwsArgumentError);
      expect(() => config.resolve('../health/'), throwsArgumentError);
      expect(
        () => config.resolve('https://otro.example.test/'),
        throwsArgumentError,
      );
    });
  });
}
