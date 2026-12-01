import 'package:material_ui/material_ui.dart';

import 'affiliation_models.dart';
import 'affiliation_service.dart';
import 'pending_affiliation_writes.dart';

/// Nombre de la variable de compilación con la versión vigente de las
/// condiciones de afiliación (`--dart-define`). No es un secreto: es el
/// mismo identificador público que el servidor exige en `terms_version`.
const String affiliationTermsVersionDefine = 'OVIAPP_AFFILIATION_TERMS_VERSION';

/// Versión de las condiciones definida al compilar, o `null` si no se
/// definió o no sirve como `terms_version` (1 a 32 caracteres).
///
/// El contrato no publica la versión vigente ni el texto de las condiciones
/// por ninguna ruta; hasta que lo haga, llega por configuración de
/// compilación. Sin ella no se puede enviar una solicitud de afiliación.
String? affiliationTermsVersionFromEnvironment() => normalizeTermsVersion(
  const String.fromEnvironment(affiliationTermsVersionDefine),
);

/// Expone a los widgets descendientes lo necesario para la afiliación.
///
/// [service] es `null` cuando la aplicación no puede hablar con el servidor
/// (por ejemplo, sin servidor configurado); en ese caso la interfaz no
/// ofrece la afiliación.
class AffiliationScope extends InheritedNotifier<PendingAffiliationWrites> {
  const AffiliationScope({
    super.key,
    required this.service,
    required PendingAffiliationWrites writes,
    required this.termsVersion,
    required super.child,
  }) : super(notifier: writes);

  final AffiliationService? service;

  /// Versión vigente de las condiciones de afiliación, o `null`.
  final String? termsVersion;

  /// Escrituras sin resultado conocido, por cuenta y rancho.
  PendingAffiliationWrites get writes => notifier!;

  /// Ámbito de afiliación, o `null` si no hay uno en el árbol.
  static AffiliationScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AffiliationScope>();

  @override
  bool updateShouldNotify(AffiliationScope oldWidget) =>
      super.updateShouldNotify(oldWidget) ||
      !identical(service, oldWidget.service) ||
      termsVersion != oldWidget.termsVersion;
}

/// Concesión que habilita solicitar la afiliación del rancho.
///
/// Es el código del catálogo de permisos de OviAPI (API-009) que exige
/// `POST R/affiliations/` (API-013). Las acciones se habilitan por la
/// concesión individual del vínculo, no por el perfil.
const String affiliationRequestGrant = 'affiliation.request';

/// Concesión que habilita solicitar la baja de la afiliación
/// (`POST R/affiliations/{id}/withdraw/`). Un dueño sin ella recibe 403.
const String affiliationWithdrawalGrant = 'affiliation.request_withdrawal';
