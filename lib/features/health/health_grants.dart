/// Concesiones del vínculo activo que usa la captura de sanidad (MOB-025).
///
/// Las funciones se habilitan por la concesión individual, nunca por el
/// perfil (ADR-004: «facultad permitida por el perfil, concesión efectiva»).
/// Son nombres técnicos del servidor; ninguno se muestra en pantalla.
library;

/// Capturar una aplicación individual o por lote (`POST A/treatments/` y
/// `POST R/treatment-batches/`, DOC-002 §1.6.7).
const String healthCapturePermission = 'health.capture';

/// Consultar sanidad: cartilla, detalle de un lote y catálogo de productos.
///
/// DOC-002 §1.6.1 no la enumera; es del catálogo de concesiones de OviAPI
/// (API-009) y la exige API-033 para leer.
const String healthReadPermission = 'health.read';

/// Validación clínica: registrar un periodo de retiro (reglas 6.1). No la
/// tiene un trabajador ni, por su perfil, un dueño.
///
/// DOC-002 §1.6.1 no la enumera; es del catálogo de concesiones de OviAPI
/// (API-009) y la exige API-033 para aceptar `retiro_*` con valor.
const String healthValidateClinicalPermission = 'health.validate_clinical';
