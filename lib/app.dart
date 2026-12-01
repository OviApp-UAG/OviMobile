import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'api/connection_status.dart';
import 'api/operation_receipts.dart';
import 'auth/auth_page.dart';
import 'config/api_config.dart';
import 'features/animals/animal_service.dart';
import 'features/animals/api_animal_service.dart';
import 'features/animals/pending_animal_registrations.dart';
import 'features/evidence/evidence_source.dart';
import 'features/pending_reviews/api_pending_review_service.dart';
import 'features/pending_reviews/pending_review_operations.dart';
import 'features/pending_reviews/pending_review_scope.dart';
import 'features/pending_reviews/pending_review_service.dart';
import 'navigation/account_only_shell.dart';
import 'navigation/app_shell.dart';
import 'navigation/destinations.dart';
import 'ranches/api_ranch_service.dart';
import 'ranches/pending_ranch_creations.dart';
import 'ranches/ranch_change_notices.dart';
import 'ranches/ranch_service.dart';
import 'ranches/ranch_service_scope.dart';
import 'pages/session_locked_page.dart';
import 'session/offline_access_policy.dart';
import 'session/session_controller.dart';
import 'session/session_navigation_coordinator.dart';
import 'session/session_protection_gate.dart';
import 'storage/device_storage.dart';
import 'storage/local_store.dart';
import 'storage/local_store_controller.dart';
import 'storage/pending_intent_store.dart';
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
    this.ranchService,
    this.animalService,
    this.pendingReviewService,
    this.evidenceSource,
    this.pendingIntentStore,
    this.sessionNavigation,
    this.destinations,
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

  /// Servicio para crear ranchos. Si no se proporciona y la API está
  /// configurada, se usa OviAPI; sin API configurada no hay servicio y la
  /// interfaz no ofrece «Crear rancho».
  final RanchService? ranchService;

  /// Servicio para consultar y registrar animales. Si no se proporciona y la
  /// API está configurada, se usa OviAPI; sin API configurada no hay
  /// servicio y «Animales» lo explica.
  final AnimalService? animalService;

  /// Servicio de «Pendientes del rancho» (MOB-018). Si no se proporciona y
  /// la API está configurada, se usa OviAPI; sin API configurada no hay
  /// servicio y la entrada no aparece.
  final PendingReviewService? pendingReviewService;

  /// De dónde sale una fotografía de evidencia (cámara o galería). Sin
  /// selector de plataforma (MOB-014) queda en `null` y adjuntar no se
  /// ofrece.
  final EvidenceSource? evidenceSource;

  /// Dónde se guardan las altas de rancho sin resultado para que sobrevivan
  /// al cierre de la aplicación. Por omisión, el almacén seguro del sistema;
  /// las pruebas de widgets, que no tienen plugins nativos, pasan uno en
  /// memoria.
  final PendingIntentStore? pendingIntentStore;

  /// Unset in production until API-028 and the native clock and unlock
  /// adapters are available. Without them only unauthenticated navigation runs.
  final SessionNavigationDependencies? sessionNavigation;

  /// Destinos opcionales del área operativa para pruebas.
  final List<AppDestination>? destinations;

  @override
  State<OviApp> createState() => _OviAppState();
}

class _OviAppState extends State<OviApp> {
  late final SessionController _session;
  late final ConnectionController _connection;
  late final LocalStoreController _localStore;

  /// Altas de rancho sin resultado conocido, por cuenta. Viven fuera de
  /// cualquier formulario y se guardan en el teléfono: sobreviven al cierre
  /// de la aplicación.
  late final PendingRanchCreations _pendingRanchCreations;

  /// Confirmaciones de cambio de rancho y de alta. Viven fuera del
  /// [MaterialApp] porque todo cambio de sesión reinicia el navegador.
  late final RanchChangeNotices _ranchChangeNotices;
  RanchService? _apiRanchService;

  /// Altas de animales sin resultado conocido, por cuenta y rancho. Viven
  /// fuera del [MaterialApp] porque todo cambio de sesión reinicia el
  /// navegador (MOB-006).
  final PendingAnimalRegistrations _pendingAnimalRegistrations =
      PendingAnimalRegistrations();
  AnimalService? _apiAnimalService;

  /// Resoluciones de duplicados y cargas de fotografías sin resultado
  /// conocido, por cuenta (MOB-018). Fuera del [MaterialApp] y guardadas en
  /// el teléfono, igual que las altas de rancho.
  late final PendingReviewOperations _pendingReviewOperations;
  PendingReviewService? _apiPendingReviewService;
  late final SessionNavigationCoordinator _navigation;
  http.Client? _ownedHttpClient;
  int? _navigatorGeneration;
  late ProtectedBackGuard _backGuard;

  @override
  void initState() {
    super.initState();
    _session = widget.sessionController ?? SessionController();
    _pendingRanchCreations = PendingRanchCreations(
      store: widget.pendingIntentStore ?? const SecurePendingIntentStore(),
    );
    _pendingReviewOperations = PendingReviewOperations(
      store: widget.pendingIntentStore ?? const SecurePendingIntentStore(),
    );
    _ranchChangeNotices = RanchChangeNotices(_session);
    _navigation = SessionNavigationCoordinator(
      _session,
      widget.sessionNavigation,
    );
    _localStore = LocalStoreController(
      access: _navigation,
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
      //
      // La consulta de acuses (ADR-005) es una sola para todas las
      // escrituras en línea con `operation_id`.
      final receipts = ApiOperationReceiptLookup(apiClient);
      _apiRanchService = ApiRanchService(apiClient, receipts: receipts);
      _apiAnimalService = ApiAnimalService(apiClient, receipts: receipts);
      _apiPendingReviewService = ApiPendingReviewService(
        apiClient,
        httpClient: client,
        receipts: receipts,
      );
      // Una sola comprobación al abrir; después, solo a petición.
      unawaited(_connection.check());
    } else {
      _connection = ConnectionController.notConfigured(config);
    }
    _session.addListener(_restorePendingRanchCreation);
    _restorePendingRanchCreation();
  }

  /// Al tener sesión, lee el alta de rancho guardada de esa cuenta para que
  /// «Cuenta y rancho» la muestre aunque la aplicación se haya cerrado. Sin
  /// servicio de ranchos no hay nada que retomar y no se lee.
  void _restorePendingRanchCreation() {
    final state = _session.state;
    if (state is ActiveSession &&
        (widget.ranchService ?? _apiRanchService) != null) {
      unawaited(_pendingRanchCreations.restore(state.account.id));
    }
  }

  @override
  void dispose() {
    _session.removeListener(_restorePendingRanchCreation);
    // Antes que la sesión: deja de escucharla y cierra la base abierta.
    _localStore.dispose();
    _pendingRanchCreations.dispose();
    _pendingAnimalRegistrations.dispose();
    _pendingReviewOperations.dispose();
    _ranchChangeNotices.dispose();
    _navigation.dispose();
    if (widget.sessionController == null) {
      _session.dispose();
    }
    _connection.dispose();
    _ownedHttpClient?.close();
    super.dispose();
  }

  /// El ámbito de «Pendientes del rancho» envuelve a los demás para no
  /// anidar un nivel más el árbol que arma [_buildApp].
  @override
  Widget build(BuildContext context) => PendingReviewScope(
    service: widget.pendingReviewService ?? _apiPendingReviewService,
    operations: _pendingReviewOperations,
    evidenceSource: widget.evidenceSource,
    child: _buildApp(context),
  );

  Widget _buildApp(BuildContext context) {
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
              child: RanchChangeNoticesScope(
                notices: _ranchChangeNotices,
                child: AnimalServiceScope(
                  service: widget.animalService ?? _apiAnimalService,
                  child: PendingAnimalRegistrationsScope(
                    registrations: _pendingAnimalRegistrations,
                    child: ListenableBuilder(
                      listenable: _navigation,
                      builder: (context, _) {
                        final generation = _navigation.generation;
                        if (_navigatorGeneration != generation) {
                          _navigatorGeneration = generation;
                          _backGuard = ProtectedBackGuard();
                        }
                        return MaterialApp(
                          key: ValueKey(generation),
                          navigatorObservers: [_backGuard],
                          title: 'OviApp',
                          debugShowCheckedModeBanner: false,
                          // La aplicación solo existe en español de México: también las
                          // etiquetas propias de Material (por ejemplo, «Pestaña 1 de 2»
                          // para lectores de pantalla) deben salir en ese idioma.
                          locale: oviLocale,
                          supportedLocales: const [oviLocale],
                          localizationsDelegates:
                              GlobalMaterialLocalizations.delegates,
                          theme: buildOviTheme(),
                          builder: (context, navigator) {
                            if (!_navigation.hasSession) return navigator!;
                            // RF-02: una cuenta sin vínculos llega a «Crear
                            // rancho» en línea. No hay rancho ni expediente
                            // que proteger: no se monta la puerta ni se da
                            // permiso alguno (ver [AccountOnlyShell]).
                            if (_navigation.isAccountOnly) return navigator!;
                            final identity = _navigation.identity;
                            final permission = _navigation.shellPermission;
                            if (identity == null || permission == null) {
                              return const _UnverifiableAccess();
                            }
                            return SessionProtectionGate(
                              controller: _navigation.protection,
                              backGuard: _backGuard,
                              policy: _navigation.policy,
                              identity: identity,
                              permission: permission,
                              metadata: _navigation.metadata,
                              contentBuilder: (_) => SessionNavigationScope(
                                coordinator: _navigation,
                                child: navigator!,
                              ),
                            );
                          },
                          home: widget.requireSignIn && !_navigation.hasSession
                              ? const AuthPage.signIn()
                              : _navigation.isAccountOnly
                              ? const AccountOnlyShell()
                              : AppShell(destinations: widget.destinations),
                        );
                      },
                    ),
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

/// «Acceso offline no disponible» para una sesión con vínculos y sin
/// autorización offline que verificar.
///
/// Es donde queda la cuenta que acaba de crear un rancho mientras ese rancho
/// no tenga autorización offline (API-028). La confirmación del alta, con su
/// advertencia de coincidencia si la hubo, se muestra aquí: de otro modo la
/// persona no sabría que el rancho se creó y podría capturarlo de nuevo. Usa
/// el texto del aviso para este caso ([RanchChangeNotice.withoutAccess]),
/// que no dice que ya trabaja en el rancho; un aviso sin ese texto (un
/// cambio de rancho) no se muestra. El aviso solo informa; no monta
/// contenido de ningún rancho ni concede permisos. Sigue pendiente hasta que
/// la persona lo descarta, así que si después hay acceso, el inicio todavía
/// lo entrega.
class _UnverifiableAccess extends StatefulWidget {
  const _UnverifiableAccess();

  @override
  State<_UnverifiableAccess> createState() => _UnverifiableAccessState();
}

class _UnverifiableAccessState extends State<_UnverifiableAccess> {
  @override
  Widget build(BuildContext context) {
    final notices = RanchChangeNoticesScope.maybeOf(context);
    final notice = notices?.peek();
    return OfflineAccessBlockedPage(
      status: OfflineAccessStatus.unverifiable,
      notice: notice == null || notice.withoutAccess == null
          ? null
          : RanchChangeNoticePanel(
              notice: notice,
              withoutAccess: true,
              onDismiss: () => setState(() => notices!.withdraw(notice)),
            ),
    );
  }
}
