import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'api/connection_status.dart';
import 'config/api_config.dart';
import 'navigation/app_shell.dart';
import 'navigation/destinations.dart';
import 'ranches/api_ranch_service.dart';
import 'ranches/pending_ranch_creations.dart';
import 'ranches/ranch_service.dart';
import 'ranches/ranch_service_scope.dart';
import 'session/session_controller.dart';
import 'storage/device_storage.dart';
import 'storage/local_store.dart';
import 'storage/local_store_controller.dart';

/// Color semilla del tema de OviApp.
const Color oviSeedColor = Color(0xFF28613D);

/// Idioma único de la aplicación: español de México.
const Locale oviLocale = Locale('es', 'MX');

/// Tema Material 3 de OviApp con controles principales de 48 px lógicos.
ThemeData buildOviTheme() {
  const minimumSize = Size(64, 48);
  return ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: oviSeedColor),
    useMaterial3: true,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: minimumSize),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: minimumSize),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: minimumSize),
    ),
  );
}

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
    this.welcomeActions,
    this.openLocalStore,
    this.ranchService,
  });

  /// Configuración de la API; por defecto [ApiConfig.fromEnvironment].
  final ApiConfig? apiConfig;

  /// Cliente HTTP; si se proporciona, quien lo crea se encarga de cerrarlo.
  final http.Client? httpClient;

  /// Contexto de sesión; si se proporciona, quien lo crea lo libera.
  final SessionController? sessionController;

  /// Acciones opcionales bajo la bienvenida de Inicio. Solo las usa la
  /// entrada de desarrollo `lib/main_dev.dart`; la entrada normal no pasa
  /// ninguna.
  final Widget? welcomeActions;

  /// Abre el almacenamiento local de una cuenta. Por omisión usa las
  /// implementaciones del teléfono (SQLCipher y almacén seguro del sistema),
  /// que solo se invocan cuando hay una sesión.
  final LocalStoreOpenFn? openLocalStore;

  /// Servicio para crear ranchos. Si no se proporciona y la API está
  /// configurada, se usa OviAPI; sin API configurada no hay servicio y la
  /// interfaz no ofrece «Crear rancho».
  final RanchService? ranchService;

  @override
  State<OviApp> createState() => _OviAppState();
}

class _OviAppState extends State<OviApp> {
  late final SessionController _session;
  late final ConnectionController _connection;
  late final LocalStoreController _localStore;

  /// Altas de rancho sin resultado conocido, por cuenta. Viven lo que vive
  /// la aplicación abierta, fuera de cualquier formulario.
  final PendingRanchCreations _pendingRanchCreations = PendingRanchCreations();
  RanchService? _apiRanchService;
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
      final apiClient = ApiClient(config: config, httpClient: client);
      _connection = ConnectionController(client: apiClient);
      // Mismo cliente y configuración que la comprobación de conexión. Va
      // sin token porque el inicio de sesión real todavía no existe; cuando
      // exista, el cliente recibirá su `accessTokenProvider`.
      _apiRanchService = ApiRanchService(apiClient);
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
    _pendingRanchCreations.dispose();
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
          child: RanchServiceScope(
            service: widget.ranchService ?? _apiRanchService,
            child: PendingRanchCreationsScope(
              creations: _pendingRanchCreations,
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
                home: AppShell(
                  destinations: widget.welcomeActions == null
                      ? null
                      : buildAppDestinations(
                          welcomeActions: widget.welcomeActions,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
