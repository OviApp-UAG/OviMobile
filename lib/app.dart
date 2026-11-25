import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'api/connection_status.dart';
import 'auth/auth_page.dart';
import 'config/api_config.dart';
import 'navigation/app_shell.dart';
import 'session/session_controller.dart';
import 'storage/device_storage.dart';
import 'storage/local_store.dart';
import 'storage/local_store_controller.dart';
import 'ui/ovi_theme.dart';

export 'ui/ovi_theme.dart' show buildOviTheme, oviSeedColor;

/// Idioma único de la aplicación: español de México.
const Locale oviLocale = Locale('es', 'MX');

/// Aplicación OviApp.
///
/// Las dependencias se reciben por constructor para poder sustituirlas en
/// pruebas. Sin argumentos, lee la configuración de compilación, crea su
/// propio cliente HTTP y arranca sin sesión.
class OviApp extends StatefulWidget {
  const OviApp({
    super.key,
    this.apiConfig,
    this.httpClient,
    this.sessionController,
    this.requireSignIn = true,
    this.openLocalStore,
  });

  /// Configuración de la API; por defecto [ApiConfig.fromEnvironment].
  final ApiConfig? apiConfig;

  /// Cliente HTTP; si se proporciona, quien lo crea se encarga de cerrarlo.
  final http.Client? httpClient;

  /// Contexto de sesión; si se proporciona, quien lo crea lo libera.
  final SessionController? sessionController;

  /// Las pruebas del área operativa pueden montarla sin establecer sesión.
  final bool requireSignIn;

  /// Abre el almacenamiento local de una cuenta. Por omisión usa las
  /// implementaciones del teléfono (SQLCipher y almacén seguro del sistema),
  /// que solo se invocan cuando hay una sesión.
  final LocalStoreOpenFn? openLocalStore;

  @override
  State<OviApp> createState() => _OviAppState();
}

class _OviAppState extends State<OviApp> {
  late final SessionController _session;
  late final ConnectionController _connection;
  late final LocalStoreController _localStore;
  http.Client? _ownedHttpClient;

  @override
  void initState() {
    super.initState();
    _session = widget.sessionController ?? SessionController();
    _localStore = LocalStoreController(
      session: _session,
      openStore: widget.openLocalStore ?? deviceLocalStoreFactory().open,
    );

    final config = widget.apiConfig ?? ApiConfig.fromEnvironment();
    if (config is ApiConfigured) {
      final client = widget.httpClient ?? (_ownedHttpClient = http.Client());
      _connection = ConnectionController(
        client: ApiClient(config: config, httpClient: client),
      );
      // Una sola comprobación al abrir; después, solo a petición.
      unawaited(_connection.check());
    } else {
      _connection = ConnectionController.notConfigured(config);
    }
  }

  @override
  void dispose() {
    // Antes que la sesión: deja de escucharla y cierra la base abierta.
    _localStore.dispose();
    if (widget.sessionController == null) {
      _session.dispose();
    }
    _connection.dispose();
    _ownedHttpClient?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      controller: _session,
      child: LocalStoreScope(
        controller: _localStore,
        child: ConnectionScope(
          controller: _connection,
          child: MaterialApp(
            title: 'OviApp',
            debugShowCheckedModeBanner: false,
            // La aplicación solo existe en español de México: también las
            // etiquetas propias de Material (por ejemplo, «Pestaña 1 de 2»
            // para lectores de pantalla) deben salir en ese idioma.
            locale: oviLocale,
            supportedLocales: const [oviLocale],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildOviTheme(),
            home: Builder(
              builder: (context) {
                if (widget.requireSignIn &&
                    SessionScope.of(context).state is NoSession) {
                  return const AuthPage.signIn();
                }
                return const AppShell();
              },
            ),
          ),
        ),
      ),
    );
  }
}
