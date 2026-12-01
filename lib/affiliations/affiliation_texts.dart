/// Textos que explican la afiliación a la persona usuaria. Resumen las
/// reglas de REGLAS_DE_NEGOCIO 2.4, 3.4 y 7.1; no son las condiciones
/// formales de ninguna asociación.
library;

/// Una solicitud pendiente o no aceptada no impide operar (RF-02, A-02).
const String affiliationDoesNotBlockText =
    'Tu rancho funciona igual sin afiliación. Una solicitud pendiente o no '
    'aceptada no te impide administrarlo ni capturar.';

/// La afiliación no da acceso automático a veterinarios (RF-02, A-02).
const String noAutomaticVetAccessText =
    'La afiliación no da acceso a los veterinarios de la asociación. Cada '
    'veterinario necesita que un dueño lo invite al rancho.';

/// Qué se comparte y qué no (REGLAS_DE_NEGOCIO 2.4).
const String sharedRecordText =
    'La asociación consulta solo el expediente compartido de este rancho. '
    'La consulta clínica y las finanzas se comparten únicamente si las '
    'concedes de forma expresa. Tu información no se publica entre '
    'productores.';

/// Cambio de autorización sobre nacimientos mientras dura el vínculo
/// (REGLAS_DE_NEGOCIO 2.4 y 3.4; A-15).
const String birthsWhileAffiliatedText =
    'Mientras la afiliación esté activa, los nacimientos registrados durante '
    'ella se corrigen con una solicitud a la asociación. Los que registraste '
    'antes de afiliarte conservan su edición directa, con historial.';

/// Cambio de autorización sobre nacimientos al salir (REGLAS_DE_NEGOCIO 2.4).
const String birthsAfterLeavingText =
    'Al salir recuperas la edición directa de los nacimientos. La versión '
    'que revisó la asociación no se borra.';

/// Alcance histórico al salir (REGLAS_DE_NEGOCIO 7.1; RF-03).
const String archiveAfterLeavingText =
    'Al salir, la asociación deja de recibir hechos nuevos. Conserva solo un '
    'expediente congelado de lo que se compartió y tramitó durante la '
    'afiliación; no ve lo que agregues o cambies después. El rancho y sus '
    'animales no se eliminan.';

/// Cómo surte efecto la baja (REGLAS_DE_NEGOCIO 2.4).
const String withdrawalProcessText =
    'La baja se registra de inmediato y detiene la compartición opcional '
    '(consulta clínica y finanzas). La salida surte efecto cuando la '
    'asociación la confirma o, si no responde, a los 5 días hábiles. Los '
    'trámites pendientes con la asociación se cierran.';

/// Un rancho tiene a lo sumo una afiliación vigente (RF-02).
const String singleAffiliationText =
    'Un rancho tiene a lo sumo una afiliación vigente. Para afiliarte a otra '
    'asociación, primero debe terminar la actual.';

/// Aviso cuando una solicitud sin resultado se resolvió mientras esta
/// pantalla no la estaba esperando (por ejemplo, se salió y se volvió a
/// entrar durante la consulta).
const String pendingSettledElsewhereTitle =
    'La solicitud pendiente ya tiene resultado.';

const String pendingSettledElsewhereMessage =
    'Abajo aparece el estado actual de la afiliación, consultado de nuevo '
    'con el servidor.';

/// Nombre que se muestra cuando el directorio no entrega el de la asociación.
const String unknownAssociationName = 'Asociación (nombre no disponible)';

/// Título del destino y de la pantalla de afiliación.
const String affiliationPageTitle = 'Afiliación';

/// Etiqueta del botón de «Cuenta y rancho» que abre la afiliación.
const String openAffiliationAction = 'Ver afiliación del rancho';

/// Etiqueta del botón para solicitar la afiliación.
const String requestAffiliationAction = 'Solicitar afiliación';

/// Etiqueta del botón para solicitar la baja.
const String requestWithdrawalAction = 'Solicitar la baja';

/// Etiqueta del botón que consulta el resultado de una escritura en duda.
const String checkResultAction = 'Consultar resultado';

/// Etiqueta del botón que reenvía una escritura que el servidor no procesó.
const String resendAction = 'Reintentar el envío';

/// Explicación cuando el vínculo no trae la concesión para solicitar.
const String missingRequestGrantText =
    'Tu cuenta no tiene la concesión para solicitar la afiliación de este '
    'rancho. La solicita un dueño del rancho que tenga esa concesión.';

/// Explicación cuando el vínculo no trae la concesión para pedir la baja.
const String missingWithdrawalGrantText =
    'Tu cuenta no tiene la concesión para solicitar la baja en este rancho. '
    'La solicita un dueño del rancho que tenga esa concesión.';

/// Aviso cuando la aplicación no conoce la versión de las condiciones.
const String termsNotConfiguredTitle =
    'Esta versión de la aplicación no tiene las condiciones de afiliación.';

const String termsNotConfiguredMessage =
    'Sin ellas no se puede enviar la solicitud. Pide a quien te entregó la '
    'aplicación que la actualice. Tu rancho sigue funcionando igual.';
