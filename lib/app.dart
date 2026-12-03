import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'affiliations/affiliation_models.dart' show normalizeTermsVersion;
import 'affiliations/affiliation_scope.dart';
import 'affiliations/affiliation_service.dart';
import 'affiliations/api_affiliation_service.dart';
import 'affiliations/pending_affiliation_writes.dart';
import 'api/api_client.dart';
import 'api/connection_status.dart';
import 'api/operation_receipts.dart';
import 'auth/auth_page.dart';
import 'auth/auth_services.dart';
import 'auth/membership_refresh_scope.dart';
import 'config/api_config.dart';
import 'conflicts/conflict_center.dart';
import 'conflicts/conflict_current.dart';
import 'conflicts/conflict_queue_port.dart';
import 'conflicts/conflict_scope.dart';
import 'features/animals/animal_service.dart';
import 'features/animals/api_animal_service.dart';
import 'features/animals/pending_animal_registrations.dart';
import 'features/diets/api_diet_service.dart';
import 'features/diets/diet_service.dart';
import 'features/diets/pending_diet_writes.dart';
import 'features/commercial/api_commercial_service.dart';
import 'features/commercial/commercial_scope.dart';
import 'features/commercial/commercial_service.dart';
import 'features/evidence/evidence_source.dart';
import 'features/finances/api_finance_service.dart';
import 'features/finances/finance_service.dart';
import 'features/exports/export_scope.dart';
import 'features/exports/export_service.dart';
import 'features/exports/online_export_gateway.dart';
import 'features/health/api_health_service.dart';
import 'features/health/health_service.dart';
import 'features/health/pending_health_captures.dart';
import 'features/indicators/api_indicator_service.dart';
import 'features/indicators/indicator_service.dart';
import 'features/pending_reviews/api_pending_review_service.dart';
import 'features/pending_reviews/pending_review_operations.dart';
import 'features/pending_reviews/pending_review_scope.dart';
import 'features/pending_reviews/pending_review_service.dart';
import 'features/producer/producer_field_tools.dart';
import 'features/transfers/api_transfer_service.dart';
import 'features/transfers/pending_transfer_writes.dart';
import 'features/transfers/transfer_service.dart';
import 'navigation/account_only_shell.dart';
import 'navigation/app_shell.dart';
import 'navigation/destinations.dart';
import 'offline_trust/offline_trust_controller.dart';
import 'offline_trust/offline_trust_frame.dart';
import 'people/api_people_service.dart';
import 'people/pending_people_operations.dart';
import 'people/people_service.dart';
import 'ranches/api_ranch_service.dart';
import 'ranches/pending_ranch_creations.dart';
import 'ranches/ranch_change_notices.dart';
import 'ranches/ranch_service.dart';
import 'ranches/ranch_service_scope.dart';
import 'pages/session_locked_page.dart';
import 'session/offline_access_policy.dart';
import 'session/api_offline_authorization.dart';
import 'session/session_controller.dart';
import 'session/session_navigation_coordinator.dart';
import 'session/session_protection_gate.dart';
import 'session/session_protection_ports.dart';
import 'session_exit/api_session_revoker.dart';
import 'session_exit/session_exit_controller.dart';
import 'session_exit/session_exit_frame.dart';
import 'session_exit/session_exit_ports.dart';
import 'storage/device_storage.dart';
import 'storage/local_store.dart';
import 'storage/local_store_controller.dart';
import 'storage/pending_intent_store.dart';
import 'sync/queue_sync_engine.dart';
import 'sync/sync_queue_port.dart';
import 'sync/sync_status_page.dart';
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
    this.peopleService,
    this.healthService,
    this.dietService,
    this.indicatorService,
    this.financeService,
    this.commercialService,
    this.affiliationService,
    this.affiliationTermsVersion,
    this.pendingReviewService,
    this.evidenceSource,
    this.pendingIntentStore,
    this.sessionNavigation,
    this.offlineTrust,
    this.sessionExit,
    this.destinations,
    this.accessTokenProvider,
    this.verifyOnlineProfile,
    this.revalidateOperationalProfile,
    this.accessService,
    this.transferService,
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
  final HealthService? healthService;

  /// Servicio de perfiles y dietas (MOB-033). Si no se proporciona y la API
  /// está configurada, se usa OviAPI.
  final DietService? dietService;
  final IndicatorService? indicatorService;
  final FinanceService? financeService;
  final CommercialService? commercialService;
  final PeopleService? peopleService;
  final AffiliationService? affiliationService;
  final String? affiliationTermsVersion;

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

  /// Contraste de tiempo y trato de retiros de acceso (MOB-021). Sin estas
  /// dependencias el módulo queda inerte.
  final OfflineTrustDependencies? offlineTrust;

  /// Cierre y cambio de sesión (MOB-022): credenciales por retirar,
  /// revocación en el servidor y módulos con pendientes propios. Sin ellas
  /// el cierre es solo local y usa el almacén seguro del sistema.
  final SessionExitDependencies? sessionExit;

  /// Destinos opcionales del área operativa para pruebas.
  final List<AppDestination>? destinations;
  final AccessTokenProvider? accessTokenProvider;
  final Future<bool> Function(ActiveSession)? verifyOnlineProfile;
  final Future<bool> Function(ActiveSession)? revalidateOperationalProfile;
  final AccessService? accessService;

  /// Transferencias entre ranchos (MOB-037). Si no se proporciona y la API
  /// está configurada, se usa OviAPI; sin API no hay servicio y la entrada
  /// no aparece.
  final TransferService? transferService;

  @override
  State<OviApp> createState() => _OviAppState();
}

class _OviAppState extends State<OviApp> {
  late final SessionController _session;
  late final ConnectionController _connection;
  late final LocalStoreController _localStore;
  final ExportService _exportService = ExportService();
  OnlineExportGateway? _onlineExportGateway;

  /// Altas de rancho sin resultado conocido, por cuenta. Viven fuera de
  /// cualquier formulario y se guardan en el teléfono: sobreviven al cierre
  /// de la aplicación.
  late final PendingRanchCreations _pendingRanchCreations;

  /// Acciones sobre personas sin resultado conocido, por cuenta. Igual que
  /// las altas de rancho: fuera de las pantallas y guardadas en el teléfono.
  late final PendingPeopleOperations _pendingPeopleOperations;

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
  CommercialService? _apiCommercialService;
  PeopleService? _apiPeopleService;
  HealthService? _apiHealthService;
  DietService? _apiDietService;

  /// Validaciones y asignaciones de nutrición sin resultado conocido, por
  /// cuenta y rancho (MOB-033).
  late final PendingDietWrites _pendingDietWrites;
  IndicatorService? _apiIndicatorService;
  FinanceService? _apiFinanceService;
  AffiliationService? _apiAffiliationService;
  late final PendingAffiliationWrites _pendingAffiliationWrites;
  final PendingHealthCaptures _pendingHealthCaptures = PendingHealthCaptures();

  /// Resoluciones de duplicados y cargas de fotografías sin resultado
  /// conocido, por cuenta (MOB-018). Fuera del [MaterialApp] y guardadas en
  /// el teléfono, igual que las altas de rancho.
  late final PendingReviewOperations _pendingReviewOperations;
  PendingReviewService? _apiPendingReviewService;
  late final SessionNavigationCoordinator _navigation;
  late final OfflineTrustController _offlineTrust;
  late final SessionExitController _sessionExit;
  http.Client? _ownedHttpClient;
  int? _navigatorGeneration;
  late ProtectedBackGuard _backGuard;
  ApiClient? _deliveryApi;
  ApiClient? _fieldToolsApi;
  int _deliveryGeneration = 0;
  int? _scheduledDelivery;
  int? _authorizationRefreshGeneration;
  Future<void> _delivery = Future.value();

  LocalStoreOpenFn get _openStore =>
      widget.openLocalStore ?? deviceLocalStoreFactory().open;

  /// Sincronización de la cola de capturas del rancho activo (MOB-020).
  late final QueueSyncEngine _queueSync;

  /// Conflictos y rechazos de la cola del rancho activo (MOB-023). Vive
  /// fuera del [MaterialApp] por la misma razón que los avisos de rancho.
  late final ConflictCenter _conflicts;
  ConflictCurrentReader? _conflictCurrentReader;

  /// Transferencias sin resultado conocido, por cuenta y rancho (MOB-037).
  late final PendingTransferWrites _pendingTransferWrites;
  TransferService? _apiTransferService;

  @override
  void initState() {
    super.initState();
    _session = widget.sessionController ?? SessionController();
    final intentStore =
        widget.pendingIntentStore ?? const SecurePendingIntentStore();
    _pendingRanchCreations = PendingRanchCreations(
      store: intentStore,
      rememberMembership: MembershipRefreshScope.maybeRead(context)?.remember,
    );
    _pendingPeopleOperations = PendingPeopleOperations(store: intentStore);
    _pendingReviewOperations = PendingReviewOperations(store: intentStore);
    _pendingAffiliationWrites = PendingAffiliationWrites(store: intentStore);
    _pendingDietWrites = PendingDietWrites(store: intentStore);
    _pendingTransferWrites = PendingTransferWrites(store: intentStore);
    _ranchChangeNotices = RanchChangeNotices(_session);
    _offlineTrust = OfflineTrustController(
      session: _session,
      openStore: _openStore,
      dependencies: widget.offlineTrust,
    );
    _navigation = SessionNavigationCoordinator(
      _session,
      _offlineTrust.guard(widget.sessionNavigation),
      verifyOnlineProfile: widget.verifyOnlineProfile,
      withdrawnRanches: widget.accessTokenProvider == null ? null : _withdrawn,
      loadGrant: widget.accessTokenProvider == null
          ? null
          : (id) => _metadataOpening(id, (store) => store.loadGrant(id)),
      saveGrant: widget.accessTokenProvider == null
          ? null
          : (grant, current) => _metadataOpening(
              grant.authorization.identity,
              (store) => store.saveGrant(grant, current),
            ),
      withdrawGrant: widget.accessTokenProvider == null
          ? null
          : (id, grant, ranches) => _metadataOpening(
              id,
              (store) => store.withdrawGrant(id, grant, ranches),
            ),
    );
    _offlineTrust.attach(_navigation);
    _localStore = LocalStoreController(
      access: _navigation,
      openStore: _openStore,
      onCaptured: _networkChanged,
    );

    RemoteSessionRevoker? sessionRevoker;
    final config = widget.apiConfig ?? ApiConfig.fromEnvironment();
    if (config is ApiConfigured) {
      final client = widget.httpClient ?? (_ownedHttpClient = http.Client());
      // Sin token: la renovación que se revoca viaja sola (MOB-022).
      sessionRevoker = ApiSessionRevoker(
        ApiClient(config: config, httpClient: client),
      );
      final businessApi = ApiClient(
        config: config,
        httpClient: client,
        accessTokenProvider: _serviceAccessToken,
      );
      _fieldToolsApi = businessApi;
      _onlineExportGateway = ApiOnlineExportGateway(businessApi);
      final receipts = ApiOperationReceiptLookup(businessApi);
      _apiRanchService = ApiRanchService(businessApi, receipts: receipts);
      _apiPeopleService = ApiPeopleService(businessApi, receipts: receipts);
      _apiAnimalService = ApiAnimalService(
        businessApi,
        receipts: receipts,
        localStore: widget.accessTokenProvider == null
            ? null
            : () => _localStore.store,
      );
      _apiCommercialService = ApiCommercialService(businessApi);
      _apiHealthService = ApiHealthService(businessApi, receipts: receipts);
      _apiDietService = ApiDietService(businessApi, receipts: receipts);
      _apiIndicatorService = ApiIndicatorService(businessApi);
      _apiFinanceService = ApiFinanceService(businessApi, receipts: receipts);
      _apiAffiliationService = ApiAffiliationService(
        businessApi,
        receipts: receipts,
      );
      _apiPendingReviewService = ApiPendingReviewService(
        businessApi,
        httpClient: client,
        receipts: receipts,
      );
      _conflictCurrentReader = ApiConflictCurrentReader(businessApi);
      _apiTransferService = ApiTransferService(businessApi, receipts: receipts);
      if (widget.accessTokenProvider != null) {
        _deliveryApi = ApiClient(
          config: config,
          httpClient: client,
          accessTokenProvider: widget.accessTokenProvider,
        );
        final clock = widget.sessionNavigation?.clock;
        if (clock != null) {
          _navigation.onlineAuthorization = ApiOfflineAuthorization(
            _deliveryApi!,
            clock,
            () {
              final state = _session.state;
              if (state is! ActiveSession) return [];
              return state.memberships.map((link) => link.ranch.id).toList();
            },
            (id) => mounted && id == _navigation.identity,
          );
        }
      }
      _connection = ConnectionController(
        client: ApiClient(config: config, httpClient: client),
      );
      // Una sola comprobación al abrir; después, solo a petición.
      _connection.addListener(_networkChanged);
      _session.addListener(_accountChanged);
      unawaited(_connection.check());
    } else {
      _connection = ConnectionController.notConfigured(config);
    }
    _sessionExit = SessionExitController(
      session: _session,
      navigation: _navigation,
      localStore: _localStore,
      connection: _connection,
      defaultRevoker: sessionRevoker,
      dependencies: widget.sessionExit,
    );
    // MOB-020. Lee la cola del almacenamiento que ya abre `_localStore`, con
    // sus mismas reglas de cuenta, rancho y bloqueo, y anota sus envíos en
    // el almacén de intenciones, en una entrada propia por cuenta.
    _queueSync = QueueSyncEngine(
      queue: LocalStoreSyncQueue(
        () => _localStore.store,
        confirmedSince: _deliveryApi == null ? null : DateTime.now(),
      ),
      // La entrega autenticada con identidad de cuenta/dispositivo pertenece
      // a LocalStore.deliver. Un segundo transporte duplicaría los envíos.
      transport: null,
      externalDelivery: _deliveryApi != null,
      attempts: intentStore,
      accessChanges: _localStore,
      serverChecks: _connection,
      serverReachable: () => _connection.status is ConnectionAvailable,
    );
    _conflicts = ConflictCenter(
      queue: LocalStoreConflictQueue(
        store: () => _localStore.store,
        changes: _localStore,
      ),
      actor: () => conflictActorOf(_session),
      actorChanges: _session,
      intents: intentStore,
      currentReader: _conflictCurrentReader,
    );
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

  Future<String> _serviceAccessToken() async {
    final session = _session.state;
    if (session is! ActiveSession) {
      throw http.ClientException('Se requiere una sesión activa.');
    }
    final token = await widget.accessTokenProvider?.call();
    if (!mounted ||
        !identical(session, _session.state) ||
        token == null ||
        token.isEmpty) {
      throw http.ClientException(
        'No hay credenciales vigentes para esta sesión.',
      );
    }
    return token;
  }

  Future<Set<String>> _withdrawn(
    OfflineIdentity identity,
    String grantId,
  ) async {
    return _metadataOpening(
      identity,
      (handle) => handle.withdrawnRanches(identity, grantId),
    );
  }

  Future<T> _metadataOpening<T>(
    OfflineIdentity identity,
    Future<T> Function(LocalStore) work,
  ) async {
    final handle = await _openStore(identity.accountId);
    try {
      return await work(handle);
    } finally {
      await handle.close();
    }
  }

  void _accountChanged() {
    _deliveryGeneration++;
    _networkChanged();
  }

  Future<void> _reconnect() async {
    await _connection.check();
  }

  Future<void> _ensureAuthorization(OfflineIdentity identity) async {
    final generation = _deliveryGeneration;
    final permission = _navigation.shellPermission;
    if (_authorizationRefreshGeneration == generation ||
        _navigation.isAccountOnly ||
        (permission != null &&
            _navigation.policy
                    .evaluate(
                      metadata: _navigation.metadata,
                      identity: identity,
                      permission: permission,
                    )
                    .status ==
                OfflineAccessStatus.valid)) {
      return;
    }
    _authorizationRefreshGeneration = generation;
    try {
      await _navigation.refreshAuthorization();
    } finally {
      if (_authorizationRefreshGeneration == generation) {
        _authorizationRefreshGeneration = null;
      }
    }
  }

  void _networkChanged() {
    final api = _deliveryApi;
    final identity = _navigation.identity;
    final session = _session.state;
    if (api == null ||
        identity == null ||
        session is! ActiveSession ||
        _navigation.onlineOnlySession != null ||
        _connection.status is! ConnectionAvailable) {
      return;
    }
    final generation = _deliveryGeneration;
    if (_scheduledDelivery == generation) return;
    _scheduledDelivery = generation;
    bool current() =>
        mounted &&
        generation == _deliveryGeneration &&
        _navigation.identity == identity;
    _delivery = _delivery
        .then((_) async {
          if (_scheduledDelivery == generation) _scheduledDelivery = null;
          if (!current()) return;
          final revalidate = widget.revalidateOperationalProfile;
          if (revalidate != null && !await revalidate(session)) return;
          if (!current()) return;
          unawaited(_ensureAuthorization(identity));
          final handle = await _openStore(identity.accountId);
          try {
            await handle.deliver(api, identity, current, (grant, ranch) {
              if (current()) {
                _navigation.observeRestrictedReceipt(identity, grant, ranch);
              }
            });
          } finally {
            await handle.close();
            if (current()) await _queueSync.refresh();
          }
        })
        .onError((Object error, StackTrace stack) {
          // Local data remain queued. A new connectivity check can resume delivery.
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: StateError(
                'No se pudo completar la sincronización local.',
              ),
              library: 'OviMobile',
            ),
          );
        });
  }

  @override
  void dispose() {
    _deliveryGeneration++;
    _session.removeListener(_accountChanged);
    _connection.removeListener(_networkChanged);
    // Antes que la sesión: deja de escucharla y cierra la base abierta.
    _session.removeListener(_restorePendingRanchCreation);
    _sessionExit.dispose();
    _queueSync.dispose();
    _conflicts.dispose();
    _localStore.dispose();
    _pendingRanchCreations.dispose();
    _pendingAnimalRegistrations.dispose();
    _pendingReviewOperations.dispose();
    _pendingPeopleOperations.dispose();
    _pendingHealthCaptures.dispose();
    _pendingDietWrites.dispose();
    _pendingAffiliationWrites.dispose();
    _pendingTransferWrites.dispose();
    _offlineTrust.dispose();
    _ranchChangeNotices.dispose();
    _navigation.dispose();
    if (widget.sessionController == null) {
      _session.dispose();
    }
    _connection.dispose();
    _ownedHttpClient?.close();
    super.dispose();
  }

  Widget _framed(Widget navigator) =>
      OfflineTrustFrame(controller: _offlineTrust, child: navigator);

  /// Avisos del cierre de sesión y salida desde pantallas sin acceso
  /// (MOB-022).
  Widget _exitFramed(Widget content) => SessionExitFrame(
    controller: _sessionExit,
    navigation: _navigation,
    child: content,
  );

  @override
  Widget build(BuildContext context) {
    Widget app = _buildApp(context);
    app = ProducerFieldToolsScope(api: _fieldToolsApi, child: app);
    app = PendingReviewScope(
      service: widget.pendingReviewService ?? _apiPendingReviewService,
      operations: _pendingReviewOperations,
      evidenceSource: widget.evidenceSource,
      child: app,
    );
    app = PendingDietWritesScope(writes: _pendingDietWrites, child: app);
    app = DietServiceScope(
      service: widget.dietService ?? _apiDietService,
      child: app,
    );
    app = TransferScope(
      service: widget.transferService ?? _apiTransferService,
      writes: _pendingTransferWrites,
      child: app,
    );
    app = PendingHealthCapturesScope(
      captures: _pendingHealthCaptures,
      child: app,
    );
    app = HealthServiceScope(
      service: widget.healthService ?? _apiHealthService,
      child: app,
    );
    app = IndicatorServiceScope(
      service: widget.indicatorService ?? _apiIndicatorService,
      child: app,
    );
    app = FinanceServiceScope(
      service: widget.financeService ?? _apiFinanceService,
      child: app,
    );
    app = PendingAnimalRegistrationsScope(
      registrations: _pendingAnimalRegistrations,
      child: app,
    );
    app = AnimalServiceScope(
      service: widget.animalService ?? _apiAnimalService,
      child: app,
    );
    app = CommercialServiceScope(
      service: widget.commercialService ?? _apiCommercialService,
      child: app,
    );
    app = PendingPeopleOperationsScope(
      operations: _pendingPeopleOperations,
      child: app,
    );
    app = PeopleServiceScope(
      service: widget.peopleService ?? _apiPeopleService,
      child: app,
    );
    app = AffiliationScope(
      service: widget.affiliationService ?? _apiAffiliationService,
      writes: _pendingAffiliationWrites,
      termsVersion:
          normalizeTermsVersion(widget.affiliationTermsVersion) ??
          affiliationTermsVersionFromEnvironment(),
      child: app,
    );
    app = ExportServiceScope(
      service: _exportService,
      onlineGateway: _onlineExportGateway,
      child: app,
    );
    app = RanchChangeNoticesScope(notices: _ranchChangeNotices, child: app);
    app = PendingRanchCreationsScope(
      creations: _pendingRanchCreations,
      child: app,
    );
    app = RanchServiceScope(
      service: widget.ranchService ?? _apiRanchService,
      child: app,
    );
    return ConflictScope(center: _conflicts, child: app);
  }

  Widget _buildApp(BuildContext context) {
    return SessionScope(
      controller: _session,
      child: LocalStoreScope(
        controller: _localStore,
        child: ConnectionScope(
          controller: _connection,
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
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: buildOviTheme(),
                builder: (context, navigator) {
                  if (!_navigation.hasSession || _navigation.isAccountOnly) {
                    return _exitFramed(_framed(navigator!));
                  }
                  final identity = _navigation.identity;
                  final permission = _navigation.shellPermission;
                  final online = _navigation.onlineOnlySession;
                  if (identity != null && online != null) {
                    final unavailable =
                        ConnectionScope.of(context).status
                            is ConnectionUnavailable;
                    return _exitFramed(
                      ListenableBuilder(
                        listenable: _offlineTrust,
                        builder: (_, _) => _offlineTrust.hold != null
                            ? _framed(
                                _UnverifiableAccess(onReconnect: _reconnect),
                              )
                            : SessionProtectionGate.online(
                                identity: identity,
                                backGuard: _backGuard,
                                controller: _navigation.protection,
                                policy: _navigation.policy,
                                serverUnavailable: unavailable,
                                verifyOnline: () async =>
                                    await _offlineTrust.allowsOnlineAccount(
                                      identity.accountId,
                                    ) &&
                                    await widget.verifyOnlineProfile!(online),
                                onReconnect: _reconnect,
                                contentBuilder: (_) => _framed(navigator!),
                              ),
                      ),
                    );
                  }
                  if (identity == null || permission == null) {
                    final blocked = _UnverifiableAccess(
                      onReconnect: identity != null && _deliveryApi != null
                          ? _reconnect
                          : null,
                    );
                    return _exitFramed(blocked);
                  }
                  final gate = SessionProtectionGate(
                    controller: _navigation.protection,
                    backGuard: _backGuard,
                    policy: _navigation.policy,
                    identity: identity,
                    permission: permission,
                    metadata: _navigation.metadata,
                    onReconnect: _deliveryApi != null ? _reconnect : null,
                    contentBuilder: (_) => SessionNavigationScope(
                      coordinator: _navigation,
                      child: _framed(navigator!),
                    ),
                  );
                  return _exitFramed(gate);
                },
                home: widget.requireSignIn && !_navigation.hasSession
                    ? AuthPage.signIn(access: widget.accessService)
                    : _navigation.isAccountOnly
                    ? const AccountOnlyShell()
                    : AppShell(destinations: widget.destinations),
              );
            },
          ),
        ),
      ),
    ).withQueueSync(
      _queueSync,
      reconnect: _deliveryApi == null ? null : _reconnect,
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
  const _UnverifiableAccess({this.onReconnect});
  final VoidCallback? onReconnect;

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
      onReconnect: widget.onReconnect,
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
