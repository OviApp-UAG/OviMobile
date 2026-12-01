# OviMobile

Aplicación móvil de OviApp para productores, trabajadores y veterinarios autorizados. Base generada con **Flutter 3.50.0 y Dart 3.14.0**, con proyectos nativos de Android e iOS.

## Qué incluye

- Inicio de sesión y registro con el logo de OviApp, validación de campos y control para mostrar u ocultar la contraseña.
- Navegación del área operativa con tres secciones: **Inicio**, **Animales** y **Cuenta y rancho**. Se muestra cuando hay una sesión activa con al menos un vínculo y la puerta de protección de sesión la admite. Los destinos se declaran en una lista (`lib/navigation/destinations.dart`).
- Área de cuenta en línea para una sesión sin vínculos (`lib/navigation/account_only_shell.dart`): una cuenta nueva llega a «Cuenta y rancho» y puede crear su primer rancho (RF-02). No tiene «Inicio» ni otros destinos y no abre datos de ningún rancho (ver «Ranchos»).
- Barra de contexto visible en todas las secciones del área operativa, con el rancho activo y la cuenta. Si no hay rancho activo muestra «Sin rancho activo». Los nombres largos se recortan a dos líneas y el lector de pantalla recibe el texto completo.
- Contexto de cuenta y rancho (`SessionController`): solo se puede activar un rancho de los vínculos activos de la cuenta y los permisos efectivos son siempre los del vínculo activo; al cambiar de rancho no se arrastran los anteriores (reglas de negocio 2.1 y ADR-004).
- Cliente de OviAPI con lector común del contrato (ADR-001 y ADR-002). Distingue éxito, error normalizado, error de transporte (sin red o tiempo agotado) y respuesta fuera de contrato (HTML, JSON no reconocido, cuerpo ausente, o encabezado `X-Request-ID` ausente o distinto de `meta.request_id`). Conserva `request_id`, tolera campos nuevos y nunca decide por el texto de `message`.
- En Inicio, estado de conexión con el servidor mediante `GET /api/v1/health/`: comprobando, disponible, sin configurar o con fallo, con botón «Reintentar». La comprobación se hace una vez al abrir y luego solo a petición; no reintenta por su cuenta.
- Mensajes en español de México que dicen qué ocurrió y qué hacer, sin códigos técnicos. Si hay `request_id`, aparece solo como «Referencia para soporte», en texto secundario.
- Interfaz fija en español de México (`es-MX`), incluidas las etiquetas propias de Material que leen los lectores de pantalla.
- Tema Material 3 con el verde de marca `0xFF395C4B`, botones de al menos 48 px lógicos y avisos con texto e icono, no solo color.
- Android 10 como mínimo (API 29), conforme al SRS, y permiso de internet.
- Almacenamiento local cifrado, una base por cuenta, con cola de capturas, acuses, borradores y copias de consulta separados por rancho (ver «Almacenamiento local»). Es la base técnica: todavía ninguna pantalla guarda ni muestra esos datos.
- Alta de ranchos independientes (RF-02): formulario «Crear rancho» con los datos mínimos del contrato, sin pedir afiliación, y conexión con `POST /api/v1/ranches/`. El rancho creado se agrega a la sesión como rancho activo, con perfil de dueño y sin heredar permisos del rancho anterior. Ver «Ranchos» para sus límites: OviAPI todavía no expone esa ruta.
- Consulta y alta de animales comprados, donados o por regularización (RF-05, RF-15; MOB-010): inventario en línea del rancho activo, búsqueda por folio exacto, ficha con folio, identidad de campo, edad con su precisión y calidad del registro, y alta con faltantes declarados para quien tenga la concesión `animals.create`, sea dueño o trabajador. Ver «Animales (MOB-010)»: no hay integración probada con OviAPI.
- Consulta del acuse de una operación (`GET /api/v1/sync/operations/{operation_id}/`, ADR-005) en `lib/api/operation_receipts.dart`. Es un puerto común para las escrituras en línea con `operation_id`; hoy lo usan el alta de ranchos y el alta de animales antes de reenviar un alta en duda.

Las entradas `lib/main.dart` y `lib/main_dev.dart` abren la pantalla de acceso, que incluye **Registrarme**. Los formularios validan los datos y muestran el aviso de indisponibilidad al intentar continuar mientras se integra OviAPI. El registro con cuentas reales requiere el aviso de privacidad versionado y la verificación del correo y teléfono.

## Cerrar sesión y cambiar de cuenta (MOB-022)

Parte de dispositivo de RF-01, RF-14 y RNF-02 (reglas de negocio 2.5, 4.2 y 4.3, ADR-004). Código en `lib/session_exit/`; detalle, límites y pendientes en [`docs/MOB-022.md`](docs/MOB-022.md).

- En «Cuenta y rancho» está «Cerrar sesión o cambiar de cuenta». Antes de cerrar se indica cuántos pendientes hay (capturas sin enviar, capturas con acuse que siguen abiertas y borradores) y se advierte que, sin respaldo, desinstalar OviApp, borrar sus datos o perder el teléfono destruye lo no enviado, y que reinstalar no renueva los 7 días sin conexión. Tener pendientes no impide cerrar.
- **Cerrar sesión no borra nada**: la cola, los acuses, los borradores y la clave quedan cifrados y ligados a su cuenta. Otra cuenta que entre en el mismo teléfono no los ve ni los envía, y la cuenta original los recupera intactos al volver. Retirar una copia de consulta ya sincronizada es otra acción y nunca incluye pendientes.
- El cierre local ocurre siempre, también sin red. Las credenciales ordinarias se retiran del cliente y la sesión se revoca con `POST auth/logout/`; si no se puede confirmar, se avisa y se completa al reconectar con una renovación retenida en un espacio propio del almacén seguro, que solo sirve para revocar.
- Después de cerrar, la pantalla de acceso muestra el resultado y, mientras una cuenta haya dejado trabajo sin enviar, la advertencia de no desinstalar. Nunca nombra a la cuenta ni al rancho ni da conteos.
- Con la autorización offline vencida o no verificable, o bloqueada sin desbloqueo disponible, la pantalla de bloqueo ofrece cerrar sesión para poder cambiar de cuenta (A-22).
- Al cambiar de cuenta se sueltan de memoria el conteo revisado, las imágenes decodificadas y el portapapeles, y cada módulo registrado deja de trabajar por la cuenta anterior.

Límites: el conteo solo alcanza al rancho activo y a las secciones que el acceso deja consultar; hoy el almacenamiento no deja retirar copias de consulta (falta el verificador de ADR-007); y sin inicio de sesión integrado no hay credenciales que retirar, así que la revocación en el servidor solo se recorre en pruebas.

## Qué sigue sin implementarse

- Integración de inicio de sesión, renovación y cierre de sesión con OviAPI. El cliente tiene un punto de extensión para el encabezado `Authorization` (`AccessTokenProvider`).
- Consulta de `auth/me/` y `ranches/` para llenar el contexto de cuenta y rancho con datos reales.
- La sincronización ADR-005 requiere que el anfitrión entregue una sesión y un token reales. Con esa integración, una comprobación de conexión envía cada captura y recupera su acuse por UUID si se perdió la respuesta. Las fotos declaradas conservan su propia identidad y acuse.
- Descarga real de paquetes de consulta (ADR-007): existe dónde guardarlos y cómo activarlos, pero no se descargan.
- El proveedor de API-028 comprueba la identidad, los permisos y el vencimiento con el reloj monotónico suministrado por el anfitrión. Conserva la concesión en SQLCipher y descuenta los ámbitos retirados al reabrirla. Queda pendiente conectar los adaptadores nativos de reloj y desbloqueo en el arranque de producción.
- Bloqueo local con PIN o biometría y recuperación de borradores en pantalla.
- Captura de partos, pesos y demás eventos. Del alta y la consulta de animales (MOB-010) siguen sin implementarse: el alta sin conexión por la cola local, la consulta de la copia offline, la fotografía de la ficha, los progenitores externos o presuntos, los identificadores físicos, la genealogía, el historial y completar faltantes (ver «Límites de esta entrega» de MOB-010).

## Ranchos

«Cuenta y rancho» lista los vínculos activos de la cuenta, cada uno con su perfil, y permite elegir el rancho activo. Los permisos efectivos son siempre los del vínculo activo; al cambiar de rancho no se arrastra ninguno del anterior (reglas de negocio 2.1).

Elegir otro rancho y agregar el rancho recién creado cambian la sesión. Por la regla de protección de sesión de MOB-006, todo cambio de sesión bloquea la aplicación y reinicia la navegación: aparece «Sesión bloqueada», la persona toca «Desbloquear» y vuelve al inicio. La confirmación («Ahora trabajas en …» o «Rancho creado. Ahora trabajas en …») no se pierde con ese reinicio: se registra antes del cambio en un aviso de un solo uso (`RanchChangeNotices`, `lib/ranches/ranch_change_notices.dart`), que vive fuera del navegador, y se muestra en el inicio al desbloquear, como región viva para lectores de pantalla y con el botón «Entendido». Si la sesión nueva no tiene autorización offline y la aplicación queda en «Acceso offline no disponible», la confirmación de un alta se muestra en esa pantalla con un texto propio (ver «La primera vez: una cuenta sin ranchos»).

- El aviso es de la cuenta y del rancho que confirma: si antes de mostrarse cambia la cuenta o el rancho activo, se descarta y no aparece a nadie (tampoco si la primera cuenta vuelve).
- Se entrega una sola vez: desaparece al tocar «Entendido» o al ir a otro destino, y no reaparece en otra reconstrucción ni tras un bloqueo posterior sin cambio de sesión.
- Si tras el cambio la aplicación queda en «Acceso offline no disponible» (página de MOB-006), el aviso no se muestra ahí; queda pendiente hasta que la sesión vuelva a admitir contenido, siempre que la cuenta y el rancho sigan siendo los mismos.

### La primera vez: una cuenta sin ranchos

RF-02 permite que una cuenta activa cree un rancho independiente aunque todavía no participe en ninguno. Por eso una sesión **sin ningún vínculo activo** no pasa por la puerta de protección de sesión de MOB-006 (que exige una autorización offline ligada a un rancho) y ve el área de cuenta (`AccountOnlyShell`): la barra de contexto con «Sin rancho activo» y «Cuenta y rancho» con «Crear rancho» y, si lo hay, el aviso de su alta pendiente.

- Esa área no concede acceso a datos de ranchos: no tiene «Inicio» ni otros destinos, no monta `SessionNavigationScope` (toda comprobación de permiso responde que no), `SessionNavigationCoordinator.shellPermission` y `localStoreAccess` siguen en `null` y el almacenamiento local no se abre. Una autorización offline guardada en el teléfono para algún rancho no cambia nada de esto, porque la cuenta no tiene un vínculo que la respalde.
- La regla es `SessionNavigationCoordinator.isAccountOnly`: sesión activa y lista de vínculos activos vacía. Los vínculos revocados no cuentan (`SessionController` solo conserva los activos).
- Una cuenta **con** vínculos y sin autorización offline sigue como antes: «Acceso offline no disponible», sin área de cuenta y sin «Crear rancho».
- En cuanto el rancho se crea, la cuenta tiene un vínculo: la sesión cambia, la aplicación deja el área de cuenta y aplica la puerta de siempre (bloqueo, desbloqueo y confirmación en el inicio, o «Acceso offline no disponible» mientras no exista API-028; ver «Límites de esta entrega»).
- La persona siempre se entera de que su rancho se creó. Si la aplicación queda en «Acceso offline no disponible», esa pantalla muestra la confirmación con un texto propio («El rancho … se creó. Quedaste como dueño responsable. Todavía no puedes trabajar en él desde este teléfono porque falta validar el acceso. No lo captures de nuevo.») y, si la hubo, la advertencia de coincidencia, con el botón «Entendido». Ahí no dice «Ahora trabajas en …» ni manda a «Cuenta y rancho», porque no sería cierto; por la misma razón, la confirmación de un cambio de rancho no se muestra en esa pantalla. El aviso solo informa: no monta contenido de ningún rancho ni concede permisos, nunca se muestra a otra cuenta y, si no se descarta, el inicio lo entrega cuando haya acceso.
- El área de cuenta no usa el bloqueo local por inactividad de MOB-006: no muestra datos de ranchos, solo el nombre de la cuenta y los datos del alta que esa misma cuenta capturó.

### Crear rancho

Con sesión y con un servicio de ranchos disponible aparece «Crear rancho» (`lib/ranches/create_ranch_page.dart`):

- Pide lo que exige `POST ranches/`: nombre (2 a 120 caracteres), país (México preseleccionado, u otro por su código de dos letras), estado, municipio, localidad, ubicación descriptiva y zona horaria (lista de zonas de México, u otra por su identificador IANA). UPP, dirección y coordenadas son opcionales; la app no genera ni verifica una UPP, y latitud y longitud se dan juntas o ninguna.
- No pide ni ofrece afiliación: el rancho es independiente y quien lo crea queda como dueño responsable.
- Es una acción en línea con `operation_id` (ADR-005). Al empezar el envío se congela el contenido: el alta queda registrada, con su identificador, sus datos y la hora del primer envío, en `PendingRanchCreations` (`lib/ranches/pending_ranch_creations.dart`), fuera del formulario y por cuenta.
- La intención se guarda en el teléfono **antes** de que salga la solicitud y solo se retira con un resultado final (ver «Dónde se guarda el alta pendiente»). Si no se puede guardar, no se envía nada y el formulario lo dice.
- Si no se sabe el resultado (sin conexión, tiempo agotado, 5xx o respuesta fuera de contrato), el formulario muestra los datos enviados en solo lectura, avisa que no se sabe si el rancho se creó y ofrece una sola acción: «Reintentar el envío». No se pueden cambiar los datos ni empezar otra alta en esa cuenta hasta conocer el resultado.
- «Reintentar el envío» sobre un alta en duda sigue la regla de reintentos de ADR-005 y **nunca reenvía sin consultar antes el acuse** (`GET sync/operations/{operation_id}/`, por `RanchService.lookupCreation`):

  | Respuesta de la consulta | Qué hace la aplicación |
  |---|---|
  | 200 con acuse `CONFIRMED` o `EVIDENCE_PENDING` y `resource_id` | Aplica el acuse: el rancho existe. Lo agrega a la sesión con el identificador del acuse y los datos del contenido congelado. No envía nada |
  | 200 con acuse `REJECTED` | Aplica el rechazo y termina el alta: con `VALIDATION_ERROR` muestra cada incidencia junto a su campo; con otro código, el mensaje del catálogo. Los datos se pueden corregir y el envío siguiente es otra operación |
  | 200 con acuse `CONFLICT`, o confirmado sin `resource_id` (canal restringido) | Termina el alta y muestra el aviso tal cual, sin afirmar que el rancho «no se creó». No envía nada |
  | 200 con acuse `UNDER_REVIEW` | El servidor ya la tiene: conserva el alta y no reenvía |
  | `404 NOT_FOUND` | El servidor confirma que no tiene resultado: solo entonces reenvía la misma operación, con el mismo identificador y el mismo contenido |
  | Sin conexión, tiempo agotado, 401, 429, 5xx, otro 4xx o respuesta fuera de contrato | No se sabe si el acuse existe: conserva el alta, no reenvía y avisa que no se pudo consultar |

  Un acuse que no cumple el contrato o que es de otra operación no se aplica: cuenta como consulta fallida. Un 404 que no es el `NOT_FOUND` normalizado (por ejemplo, HTML de un proxy) tampoco autoriza a reenviar.
- Ese alta en duda sobrevive a salir del formulario, a cerrar sesión y a que el proceso de la aplicación termine: el diálogo de salida lo dice, al volver a «Crear rancho» aparece el mismo contenido congelado y «Cuenta y rancho» muestra un aviso persistente (icono y texto) con el botón «Reintentar el alta». El alta de una cuenta nunca se muestra a otra; reaparece solo si vuelve la misma cuenta.
- **Al volver, el acuse se consulta solo.** Si la cuenta regresa con un alta en duda guardada en el teléfono (por ejemplo, tras cerrarse la aplicación con el envío en vuelo), «Cuenta y rancho» consulta su acuse una vez, sin que la persona lo pida (`PendingRanchCreations.checkOnReturn`). Si el acuse confirma el rancho, lo aplica: lo agrega a la sesión, retira la intención del teléfono y muestra la confirmación de siempre, también si la persona salió de «Cuenta y rancho» mientras se consultaba (el rancho queda activo y la sesión se bloquea, como en toda alta). Si la aplicación se cierra antes de que llegue la respuesta, la intención sigue en el teléfono y se consulta de nuevo al volver. Esa consulta automática **nunca envía ni reenvía**: sin acuse, con un acuse rechazado, en conflicto o en revisión, o si la consulta falla, el alta sigue en duda con su aviso y la persona la retoma con «Reintentar el alta», donde puede ver el resultado y corregir los datos. Para una cuenta sin vínculos, «Cuenta y rancho» es lo primero que ve al entrar; una cuenta con otros ranchos la consulta al abrir esa sección. Un alta que quedó en duda sin que el proceso terminara no se consulta sola: acaba de fallar y no hay esperas automáticas.
- Al tener sesión, la aplicación lee del teléfono el alta guardada de esa cuenta. Hasta saberlo no ofrece «Crear rancho»; si la lectura falla, lo avisa («No se pudo revisar si hay un alta de rancho pendiente en este teléfono») con el botón «Revisar de nuevo» y sigue sin ofrecerlo, porque podría existir un alta en duda y crearse el rancho dos veces. Un alta que se guardó con un envío sin respuesta vuelve en duda.
- `401` (acceso vencido) y `429` (demasiadas solicitudes) dicen que el servidor no procesó la solicitud: el alta se conserva igual, congelada y con el mismo identificador, para reintentar el mismo envío más tarde o tras recuperar el acceso. Si nunca hubo un resultado desconocido, el formulario y «Cuenta y rancho» dicen que el servidor no procesó el alta, no que no se sabe si se creó, y el reintento reenvía sin consultar: no hay resultado que buscar.
- Quien decide si el alta se retira es `PendingRanchCreations`. Para la respuesta de un envío (`POST ranches/`) usa `RanchCreationFailed.kind` (`outcomeUnknown`, `retryLater` o `knownRejection`) y el historial del alta (`PendingRanchCreation.inDoubt`, que se marca con el primer resultado desconocido y no se borra hasta que el alta termina). En la columna de la derecha, el reenvío solo ocurre después de que la consulta del acuse respondió 404:

  | Respuesta de `POST ranches/` | Primer envío (nunca estuvo en duda) | Reenvío de un alta en duda (tras 404 del acuse) |
  |---|---|---|
  | 201 | termina | termina |
  | `400 VALIDATION_ERROR`, `409 IDEMPOTENCY_CONFLICT` | termina | termina |
  | 401, 429 | se conserva | se conserva |
  | Otro 4xx (403, 404, 409 de estado o versión, 413, 415…) | termina como rechazo conocido | se conserva en duda |
  | 5xx, sin conexión, tiempo agotado, fuera de contrato | se conserva y queda en duda | se conserva |

- Un 4xx que no es de validación ni de idempotencia solo es rechazo conocido si el alta nunca estuvo en duda: entonces el formulario dice que el rancho no se creó y deja corregir los datos. Sobre un alta en duda (por ejemplo, tiempo agotado, acuse ausente y luego 403 al reenviar), esa respuesta habla del reenvío y no de lo que pasó con el primer envío, que podía seguir en curso cuando se consultó («un 404 no demuestra que una petición previa no siga en curso», ADR-005): el formulario sigue congelado, muestra el mensaje del catálogo y aclara que sigue sin saberse si el rancho se creó. El siguiente reintento vuelve a consultar el acuse, que dirá si el primer envío llegó. Después de un rechazo conocido o de validación los datos se pueden corregir y el envío siguiente es otra operación, con identificador nuevo.
- `409 IDEMPOTENCY_CONFLICT` no significa que el rancho no se creó: el primer envío con ese identificador conserva su resultado. Se muestra el mensaje del catálogo, que pide revisar lo registrado antes de intentar de nuevo, y el alta en duda se retira porque reintentar con ese identificador daría siempre el mismo 409.
- Si la sesión cambia de cuenta con el formulario abierto, el formulario se cierra sin enviar. Si cambia mientras un alta está en curso, su resultado actualiza solo el alta en duda de la cuenta que la envió: el rancho no se agrega a la otra cuenta ni se le muestran avisos.
- Los rechazos del servidor (`400 VALIDATION_ERROR`) se muestran junto a cada campo, también los del país y la zona horaria elegidos de la lista, y se conserva lo capturado.
- Los límites de longitud se cuentan en caracteres Unicode, no en unidades UTF-16. La zona horaria acepta identificadores IANA con la forma `Area/Ubicacion` y `UTC`.
- Una respuesta 201 cuyo Rancho no cumple el contrato (identificador que no es UUID, versión fuera de 1 a 2147483647, `created_at`/`updated_at` sin forma de instante con zona, país que no es de dos letras o UPP vacía) se trata como resultado desconocido, no como éxito.
- Si el servidor advierte una coincidencia con otro rancho, la advertencia viaja en el mismo aviso de un solo uso que la confirmación del alta y se ve al desbloquear (o en «Acceso offline no disponible», si el rancho nuevo todavía no tiene autorización offline); no contiene ningún dato del otro rancho y los ranchos nunca se fusionan.

### Dónde se guarda el alta pendiente

El repositorio tiene dos lugares protegidos (MOB-002) y cada uno sirve para una cosa distinta:

| Lugar | Qué guarda | Por qué |
|---|---|---|
| Base cifrada de la cuenta (SQLCipher, `lib/storage/`) | Cola de capturas offline, acuses, borradores y copias de consulta, siempre con `ranch_id` | Solo se abre con una autorización offline vigente ligada a un rancho (ADR-005, «Cola local») |
| Almacén seguro del sistema (Android Keystore), espacio `ovimobile_local_db_keys` | La clave de cada base | Nunca se guarda dentro de la base que protege |
| Almacén seguro del sistema, espacio `ovimobile_pending_intents` (`PendingIntentStore`, `lib/storage/pending_intent_store.dart`) | La intención de una escritura **en línea** sin resultado: el alta de un rancho (por cuenta) y la solicitud de afiliación o de baja (por cuenta y rancho; ver «Afiliación») | Una cuenta que crea su primer rancho no tiene rancho ni autorización offline, así que no puede abrir la base; y abrirla para esto daría acceso a datos de ranchos |

- Una entrada por cuenta. Su nombre usa el SHA-256 de la cuenta, no el identificador. El contenido es un JSON con la versión del formato, la cuenta, el `operation_id`, la hora del primer envío, si está en duda y el borrador tal como se capturó (latitud y longitud como texto, para reenviar exactamente el mismo cuerpo). No guarda tokens ni contraseñas.
- Se escribe antes de enviar, ya marcada como en duda: si el proceso termina con la solicitud en vuelo, al volver se consulta el acuse. Si la respuesta fue 401 o 429 y el alta nunca estuvo en duda, se reescribe como no procesada.
- Se borra solo con un resultado final. Si el borrado falla, al volver el acuse lleva al mismo resultado sin otro envío.
- Una entrada ilegible, de otra versión o de otra cuenta no se borra ni se ignora: la lectura queda fallida y no se ofrece «Crear rancho» en esa cuenta.
- No añade ninguna migración ni toca el esquema de la base: no interfiere con la cola de sincronización.

### Límites de esta entrega

- **No está integrada con un servidor.** OviAPI aún no implementa `ranches/` (API-011) ni el inicio de sesión real (API-006); el registro y la verificación de contactos (API-005) están en revisión y la app tampoco los usa todavía (MOB-004). `ApiRanchService` y la consulta de acuses se probaron contra el contrato con respuestas simuladas, no contra OviAPI. Como la aplicación arranca en la pantalla de acceso y el inicio de sesión todavía no está integrado, hoy ninguna persona llega a tener sesión en la aplicación instalada: «Crear rancho» lo recorren las pruebas de widgets, que establecen la sesión después de montar la aplicación en su pantalla de acceso. El cliente HTTP va sin token por la misma razón; contra un servidor real, la consulta del acuse respondería 401 y el alta se conservaría.
- **Huecos del contrato** (`CONTRATOS_API.md`) que impiden completar la integración y que no se resolvieron inventando campos:
  - No define cómo viaja la advertencia de coincidencia en la respuesta de `POST ranches/`. `ApiRanchService` siempre entrega «sin coincidencia»; el aviso solo se comprueba en las pruebas de widgets.
  - `POST ranches/` devuelve el rancho, pero no el vínculo ni las concesiones de quien lo creó. La app agrega el vínculo como dueño con permisos vacíos hasta que exista una consulta que los entregue.
  - El catálogo de países no existe; por eso solo se ofrece México u otro código escrito a mano.
- **No implementado en esta entrega** (el contrato sí lo permite):
  - Cargar el vínculo propio con cada rancho. `GET R/members/` permite a cada persona leer su propio vínculo «por `me`» (`CONTRATOS_API.md`, tabla de miembros), pero la app no lo usa; además, el contrato no detalla la forma exacta de ese filtro. Por eso todavía no se carga «mis ranchos con mi perfil en cada uno» desde el servidor.
  - Reintentos automáticos con espera. ADR-005 pide procesar los pendientes al recuperar la conexión, con esperas de 5, 15 y 60 segundos y luego cada 5 minutos, y respetar `Retry-After`. Aquí solo hay una consulta automática del acuse al volver con un alta en duda guardada; el reenvío, y cualquier consulta posterior, ocurren cuando la persona toca «Reintentar el envío». La aplicación no detecta que la conexión regresó, no programa esperas y no lee `Retry-After`. Un `401` conserva el alta, pero la renovación única de acceso de ADR-004 depende del inicio de sesión real, que no existe.
- **Un alta en duda sin acuse cuyo reenvío recibe siempre 403 o 404 se queda en duda.** Si la consulta del acuse responde 404 y el reenvío de la misma operación recibe de forma permanente un 403 o un 404 (por ejemplo, porque la cuenta ya no puede crear ranchos), el alta se conserva en duda y la persona no puede capturar otra en esa cuenta: el contrato advierte que un 404 del acuse no prueba que el primer envío no siga en curso, y retirarla permitiría un segundo rancho. Cada reintento vuelve a consultar el acuse, así que si el primer envío llegó, se aplica. El contrato no define cuándo puede darse por perdido un envío sin acuse; hasta que lo haga, no se inventa un plazo.
- **Un acuse `UNDER_REVIEW` deja el alta conservada.** El contrato no define una revisión para `POST ranches/`; si el servidor la respondiera, la aplicación no reenvía y espera a que una consulta posterior traiga el resultado.
- **El rancho que se aplica desde un acuse lleva los datos del contenido congelado.** El acuse solo trae el identificador y la versión del recurso, no el Rancho; el nombre que se muestra es el que se envió. La advertencia de coincidencia tampoco viaja en el acuse.
- **Un rechazo o un conflicto solo se ve en el momento.** ADR-005 pide para la cola offline que «los rechazos o conflictos sigan visibles hasta resolverse». El alta de un rancho es una escritura en línea que no pasa por esa cola: cuando su acuse (o la respuesta del envío) trae un rechazo o un conflicto, el formulario lo muestra y deja corregir, pero la intención se retira y, si la persona sale, no queda un registro local de ese resultado. El acuse sigue consultable en el servidor.
- **Un resultado que llega con el formulario ya cerrado por un cambio de sesión no se agrega a la sesión.** Si la cuenta cambia mientras el alta está en curso, el resultado actualiza la intención de la cuenta que la envió, pero el rancho creado no se incorpora a ninguna sesión; aparecerá cuando la lista de ranchos venga del servidor (`GET ranches/`, sin integrar).
- **Una entrada guardada ilegible no tiene salida dentro de la aplicación.** No se borra para no perder un alta en duda; «Revisar de nuevo» solo ayuda si el fallo era pasajero. Si la entrada quedó dañada o es de un formato que esta versión no entiende, la única salida hoy es borrar los datos de la aplicación, después de revisar la lista de ranchos.
- **La confirmación del alta en «Acceso offline no disponible» queda fuera del bloqueo local.** Esa pantalla no pasa por la puerta de MOB-006, así que la confirmación muestra el nombre del rancho recién creado sin pedir desbloqueo y no se tapa en la lista de aplicaciones recientes, hasta que la persona toca «Entendido» o cambia la sesión. Es el rancho que esa misma cuenta acaba de capturar; no se muestra ningún otro dato.
- **Con una autorización offline real, la confirmación podría anunciarse dos veces.** Tras todo cambio de sesión el coordinador de MOB-006 vuelve a leer la autorización y, mientras llega, la aplicación muestra «Acceso offline no disponible». Con la lectura real (almacén seguro) ese instante puede durar un cuadro, y en él la confirmación del alta se mostraría y se anunciaría a lectores de pantalla antes de «Sesión bloqueada»; después el inicio la entrega de nuevo. Con las dependencias de prueba la lectura termina antes del primer cuadro y no se observa. Corregirlo necesita que el coordinador distinga «leyendo» de «sin autorización», lo que corresponde a API-028.
- **El área de cuenta no se oculta en la lista de aplicaciones recientes.** Queda fuera de la puerta de MOB-006, que es la que tapa el contenido en segundo plano. Solo muestra el nombre de la cuenta y, con el formulario abierto, los datos del rancho que esa misma cuenta está capturando.
- **El almacén seguro de intenciones no se ha ejercitado en un teléfono.** `SecurePendingIntentStore` usa el mismo complemento y las mismas opciones que el almacén de claves de MOB-002, en otro espacio de nombres. Las pruebas de host usan un doble en memoria y modelan el reinicio del proceso creando otra instancia sobre el mismo almacén; no hay todavía una prueba de integración en dispositivo ni un ensayo que mate el proceso real con un alta en vuelo. Igual que con las claves de las bases, no está verificado que la entrada sobreviva al reinicio del teléfono.
- **El alta pendiente se queda en el teléfono donde se envió.** Si la persona cambia de teléfono o desinstala la aplicación con un alta en duda, esa intención se pierde (la aplicación no hace copias de seguridad); debe revisar su lista de ranchos antes de capturar de nuevo.
- **Un rancho recién creado no tiene autorización offline.** El vínculo se agrega como dueño con permisos vacíos y la autorización offline solo la entregará API-028 (`POST sync/authorization/` con el rancho nuevo), que no existe. Mientras tanto, con la puerta de MOB-006, crear un rancho deja la aplicación en «Acceso offline no disponible»: el rancho queda en la sesión y activo y esa pantalla muestra la confirmación del alta, pero no hay contenido ni forma de volver a «Cuenta y rancho» hasta que exista la autorización. Las pruebas que recorren el flujo completo usan una dependencia de prueba que simula al servidor autorizando al dueño (`ownerAuthorizedSessionNavigation`, en `test/support/ranch_fakes.dart`), y una prueba aparte comprueba el caso sin autorización.
- **Con vínculos y sin protección de sesión no hay contenido.** `lib/main.dart` no pasa dependencias de protección de sesión (`sessionNavigation` es `null` hasta que existan API-028 y los adaptadores nativos de reloj y desbloqueo), así que la puerta de MOB-006 bloquea toda sesión que tenga algún vínculo. Una cuenta sin vínculos sí llega a «Crear rancho»; después de crear su primer rancho queda, como cualquier otra, en «Acceso offline no disponible» hasta que exista esa autorización. Una cuenta que ya tiene vínculos y no tiene autorización offline tampoco llega a «Crear rancho» para dar de alta otro; si esa cuenta tiene un alta en duda guardada en el teléfono, la intención se conserva, pero su acuse no se consulta ni se puede retomar hasta que la cuenta vuelva a tener acceso.
- `ApiRanchService.listRanches` lee `GET ranches/` con la paginación de ADR-003, pero ninguna pantalla lo usa todavía.
- No se guardan borradores del formulario antes de enviarlo: solo el contenido de un alta ya enviada y sin resultado conocido.

## Animales (MOB-010)

Destino «Animales» (`lib/features/animals/`). Implementa la parte móvil en línea de RF-05 y RF-15 contra `CONTRATOS_API.md` 1.6.5 y 1.6.3:

| Ruta | Uso |
|---|---|
| `GET /api/v1/ranches/{ranch_id}/animals/?page=&page_size=&ordering=folio[&folio=]` | Lista paginada (ADR-003) ordenada por folio; filtro de folio exacto; búsqueda de un progenitor del rancho |
| `GET /api/v1/ranches/{ranch_id}/animals/{animal_id}/` | Ficha |
| `POST /api/v1/ranches/{ranch_id}/animals/` | Alta: `AnimalCompra` + `motivo_ingreso` + `operation_id` (ADR-005) |
| `GET /api/v1/sync/operations/{operation_id}/` | Acuse de un alta en duda, antes de reenviarla (ADR-005, «Reintentos») |
| `GET /api/v1/ranches/{ranch_id}/` | Referencia del dueño oficial (`official_owner_id`) para el alta de una cuenta que no es dueña del rancho. **Fuente propuesta, pendiente de API-016**: DOC-002 no enumera ese campo en esta respuesta (ver límites) |
| `GET /api/v1/catalogs/?kind=BREED` y `?kind=COLOR` | Razas y colores |

**Lista.** Explica cada estado sin tratarlo como error: sin sesión, sin rancho activo, vínculo sin `animals.view`, servidor sin configurar, cargando, error con «Reintentar» y referencia de soporte, vacío y lista. Cada renglón muestra el folio destacado, sexo, raza y la calidad del registro con icono y texto. Muestra el total filtrado del servidor; «Cargar más» pide la página siguiente solo a petición, y una respuesta de una consulta anterior (por ejemplo, la que llega tarde tras cambiar el filtro de folio) se descarta y no pisa lo visible. Un doble toque en «Registrar animal», «Reintentar» o una ficha abre una sola página. La búsqueda es por folio exacto, sin distinguir mayúsculas ni espacios de borde.

**Ficha.** Folio al frente; sexo, raza, color e ingreso; edad con su precisión: con nacimiento exacto, la fecha y la edad calculada; con estimación, «Edad aproximada», su fecha de estimación y la edad aproximada a hoy, nunca una fecha de nacimiento derivada; sin dato, «Nacimiento sin registrar». Los campos que el servidor omite por permiso (`etapa`, `fecha_nacimiento`, `edad_estimada`, `corral_id`; 1.6.1: «se omiten», no se vuelven `null`) se distinguen de `null`: la ficha dice que no están disponibles con los permisos del perfil y no afirma «sin registrar» ni «sin calcular»; un animal sin ellos no invalida la página. Calidad del registro, alerta «Pendiente de evidencia» (A-12: estado `EVIDENCE_PENDING`, faltante pendiente de `evidence_ids` o `evidence_ids` vacío, el mismo criterio en ficha y lista, también en una ficha provisional) y faltantes pendientes con campo, motivo y fecha de registro. Padres cuando el servidor los incluye: «Desconocido» se muestra como tal, distinto de un externo (A-28). Estado de inventario, etapa (marcada «estimada» si no hay nacimiento exacto) y gestación; un código que esta versión no reconoce se muestra como «no reconocido», nunca como un estado conocido. Ninguna pantalla muestra identificadores internos (UUID); solo la referencia de soporte en los avisos de error.

**Catálogos.** La app no tiene ninguna lista fija de códigos de raza o color: el contrato publica las etiquetas iniciales (reglas 5.1), no los códigos. Para capturar solo se ofrecen las entradas activas y vigentes ese día (`valid_from` ≤ hoy y, si existe, `valid_until` ≥ hoy); para mostrar, la etiqueta del catálogo (también la de una entrada inactiva) o «Código no reconocido: …». `AnimalCatalog.toOptionMap()` entrega el mapa código → etiqueta que espera la captura de partos (MOB-015). El sexo es el enum fijo del contrato con las etiquetas de 5.1.

**Alta** («Registrar animal»):

- Se ofrece según la **concesión** del vínculo activo: «Registrar animal» aparece con `animals.create`, sea cual sea el perfil (RF-05: «dueño/trabajador con captura»; el contrato de `POST R/animals/` exige `animals.create`). Sin esa concesión no aparece. Los permisos son los del rancho activo: al cambiar de rancho no se arrastra la concesión del anterior.
- **Propietario** (`propietario_id`, obligatorio; «debe ser dueño/custodio válido del rancho»). Nada viene preseleccionado y sin la confirmación no se envía:
  - Una cuenta **dueña** del rancho (perfil `OWNER` de su vínculo) confirma «Soy el propietario de este animal» y se envía su propia cuenta.
  - Una cuenta **que no es dueña** (por ejemplo, un trabajador con `animals.create`) no puede ser la propietaria. Al abrir el formulario se pide al servidor la referencia del dueño oficial del rancho (`AnimalService.loadOwnerReference`, que lee `official_owner_id` de `GET R/`; es una fuente propuesta, no definida por DOC-002: ver «Propietario» en los límites). Si llega, la persona confirma «El propietario es el dueño oficial de …» y se envía esa referencia; ella queda como responsable de los faltantes que declare. La referencia nunca se muestra, se inventa ni se toma de otro rancho.
  - Si el servidor responde el Rancho **sin** ese campo, o la cuenta no puede consultar el rancho (403 o 404), la pantalla explica que la cuenta todavía no puede indicar al propietario y no muestra el formulario: no se captura un alta que no se podrá enviar. **Con OviAPI como está hoy en `testing`, ese es el resultado para un trabajador** (ver «Propietario» en los límites). Si la consulta falla por otra causa (sin conexión, 401, 429 o 5xx), muestra el error con «Reintentar».
  - La referencia vale para el formulario abierto. Si un alta rechazada vuelve a quedar editable y el servidor ya no entrega la referencia, no se muestra el formulario ni se reutiliza la anterior; si entrega otra, la confirmación del propietario se pide de nuevo.
- Obligatorios, sin nada preseleccionado: folio, sexo, raza, color, motivo de ingreso (compra, donación o regularización), fecha de ingreso, qué se sabe del nacimiento, del peso, de la madre y del padre, y la confirmación de quién es el propietario.
- Folio: se recortan los bordes; de 1 a 20 letras, dígitos, guion o guion bajo; se conserva tal cual (ceros y mayúsculas) y se compara sin distinguir mayúsculas. Usa el mismo mensaje que la captura de partos.
- Sexo «No determinado» solo como provisional, con motivo; genera un faltante `sexo`.
- Nacimiento: fecha exacta (no futura ni posterior al ingreso), edad aproximada (años ≥ 0, meses 0–11 y fecha de estimación) o «No se conoce» con motivo (faltante `fecha_nacimiento`). Nunca las dos alternativas.
- Peso actual: kilogramos de 0.01 a 9,999.99 con hasta dos decimales (punto o coma al capturar, número JSON con punto al enviar) y su fecha, o «No se pudo pesar» con motivo (faltante `peso_actual_kg`). Sin peso no se envía fecha de peso.
- Madre y padre: «Desconocido» (objeto Progenitor `UNKNOWN` explícito con motivo, nunca un UUID vacío ni un externo inventado), «Animal de este rancho» (se busca por folio exacto en el rancho activo; se rechaza una madre registrada como macho o un padre como hembra; certeza declarada o documentada) o «Sin capturar por ahora» con motivo (se omite y genera faltante `madre`/`padre`).
- Motivos de 10 a 1,000 caracteres Unicode. Fechas `AAAA-MM-DD` existentes y no posteriores a la fecha del dispositivo.
- Antes de enviar, «Antes de registrar» dice que se enviará sin fotografía, qué faltantes se declararon y que la calidad final la calcula el servidor; no anticipa cuál será.
- Los errores se muestran en cada dato, el aviso general es región viva y el foco va al primer dato con problema. Al salir con datos capturados se pide confirmación.

**Resultados del alta** (`ApiAnimalService`):

- `201` con un Animal válido cuyo folio coincide (normalizado) con el enviado: registrado. La lista se actualiza y el aviso dice la calidad que calculó el servidor y qué queda pendiente, con «Ver ficha». Si trae `meta.receipt`, debe ser de esta operación y de este animal.
- `202` con acuse `UNDER_REVIEW` de esta operación: «quedó en revisión», sin afirmar que se registró.
- `409 ANIMAL_FOLIO_CONFLICT`: el formulario sigue editable y el folio dice «Ese folio ya está ocupado en este rancho. Elige otro.», sin datos de la otra ficha (A-04).
- `400 VALIDATION_ERROR`: cada `details[].field` se asigna a su dato (incluidos `madre.*`, `padre.*` y `faltantes[i]`, que va al motivo del faltante `i`) solo si ese dato está en pantalla con la opción elegida; el resto, incluida una ruta de un dato oculto (por ejemplo `peso_actual_kg` con «No se pudo pesar»), va al aviso general sin perder el mensaje.
- `409 IDEMPOTENCY_CONFLICT`: se conserva el primer resultado (ADR-005). El formulario queda en solo lectura con el mensaje del catálogo y su única acción es «Volver a la lista» para revisar si el animal ya aparece; ese contenido no se vuelve a enviar.
- `401` y `429`: el servidor no procesó la solicitud. El alta se conserva congelada con el mismo `operation_id` y se reintenta la misma más tarde o tras recuperar el acceso, sin borrar la captura.
- Otros 4xx (403, 404, 409 de estado o versión, 413, 415…): rechazo conocido **solo en un primer envío** que nunca estuvo en duda; el formulario vuelve a ser editable. Sobre un alta que ya tuvo un resultado desconocido no dicen qué pasó con aquel envío: el alta se conserva en duda.
- Sin conexión, tiempo agotado, 5xx, `202` sin acuse válido o cualquier respuesta fuera de contrato: **resultado desconocido**; el alta queda marcada «en duda» y la marca no se borra hasta que un resultado la termine.

**Altas en duda** (`PendingAnimalRegistrations`, fuera del `MaterialApp`, por cuenta y rancho): el alta se registra antes de enviarse con su `operation_id`, su borrador congelado y la hora del primer envío. Mientras se conserva, el formulario queda en solo lectura con una única acción, «Reintentar el envío»; «Animales» muestra un aviso por cada alta conservada del rancho activo, con «Reintentar». Los textos dicen lo que se sabe: «No sabemos si el animal se registró» si estuvo en duda (con el mensaje del catálogo de la última respuesta y la aclaración de que sigue sin saberse), o que el envío no se procesó (401/429 en un alta que nunca estuvo en duda); nunca «El animal no se registró» sobre un alta en duda. Si el servicio falla con un `Error` de programación, el alta no se queda «Enviando»: queda en duda y el error se informa. Mientras haya un alta en duda o en curso con un folio (normalizado) en un rancho, esa cuenta no puede empezar otra con ese folio en ese rancho; con otro folio, o con el mismo folio en otro rancho, sí. Nunca se muestra ni se reintenta desde otra cuenta u otro rancho, y sobrevive al bloqueo y reinicio del navegador y al cierre de sesión.

**Un alta en duda nunca se reenvía sin consultar antes su acuse** (ADR-005, «Reintentos»: «se consulta primero el acuse. Si existe se aplica su estado; si no existe se reenvía la misma operación, nunca una nueva. Si la consulta falla, se conserva la cola y se espera»). «Reintentar el envío» sobre un alta en duda llama a `AnimalService.lookupRegistration` (`GET sync/operations/{operation_id}/`, el mismo puerto `lib/api/operation_receipts.dart` que usa el alta de ranchos). Mientras dura la consulta (del acuse o de la ficha que confirma) el botón dice «Consultando…»; si tras un 404 se reenvía, dice «Enviando…» (`PendingAnimalRegistrations.isConsulting`):

| Respuesta de la consulta | Qué hace la aplicación |
|---|---|
| 200 con acuse `CONFIRMED` o `EVIDENCE_PENDING` y `resource_id` | El animal existe. Como el acuse no trae el expediente, se consulta su ficha con `GET A/` por el animal que el acuse identifica y se muestra el mismo aviso de registrado, con «Ver ficha». No se envía nada |
| Lo anterior, pero la ficha no se puede cargar, o el acuse viene sin `resource_id` (es anulable; el canal restringido lo omite) | Termina el alta como confirmada («El servidor confirmó el alta del folio …»), pide buscarla en la lista y no capturarla de nuevo, sin afirmar por qué falta la ficha. No se envía nada |
| 200 con acuse `UNDER_REVIEW` | «Quedó en revisión», igual que un 202. No se reenvía |
| 200 con acuse rechazado o en conflicto y error `VALIDATION_ERROR` o `ANIMAL_FOLIO_CONFLICT` | Termina el alta: el formulario vuelve a ser editable con cada mensaje en su dato (o el del folio ocupado) |
| 200 con otro acuse `CONFLICT` (estado, versión o idempotencia) | Termina el alta: solo lectura con «Volver a la lista», sin afirmar si el animal existe |
| 200 con otro acuse `REJECTED` | Termina el alta como rechazo conocido, con el mensaje del catálogo; los datos se pueden corregir |
| `404 NOT_FOUND` | El servidor confirma que no tiene resultado: solo entonces reenvía la misma operación, con el mismo identificador y el mismo contenido |
| Sin conexión, tiempo agotado, 401, 429, 5xx, otro 4xx o respuesta fuera de contrato | No se sabe si el acuse existe: conserva el alta en duda, no reenvía y dice «No se pudo consultar si el animal ya se registró» |

Un acuse que no cumple el contrato o que es de otra operación no se aplica: cuenta como consulta fallida. Un alta que el servidor dijo no haber procesado (401 o 429) y que nunca estuvo en duda se reenvía sin consultar: no hay resultado que buscar. Tras un 404 del acuse, la respuesta del reenvío se trata con la tabla de `PendingAnimalRegistrations.settles` (201/202, 400, 409 de folio o de idempotencia terminan; otro 4xx sobre un alta en duda la conserva, y el siguiente reintento vuelve a consultar el acuse).

### Límites de esta entrega

- **No está integrada con un servidor.** `ApiAnimalService` se probó contra el contrato con respuestas simuladas, no contra OviAPI (API-015 y API-016): no hay integración probada, y una interfaz con datos simulados no sustituye la integración aceptada. Como la aplicación arranca en la pantalla de acceso y el inicio de sesión todavía no está integrado, hoy «Animales» no es alcanzable en la aplicación: solo lo recorren las pruebas de widgets. Además, en producción la puerta de protección de sesión de MOB-006 bloquea toda sesión mientras no existan API-028 y los adaptadores nativos (ver «Ranchos»).
- **Alta solo en línea.** El alta sin conexión por la cola local (`ANIMAL_CREATE` en `sync/operations/`, reglas 4.1) no se implementa: la lista de tipos de la cola es de otro módulo y nada envía la cola todavía (MOB-020).
- **Consulta solo en línea.** No se lee la copia offline descargada (MOB-019).
- **Fotografía.** La app aún no puede subir archivos (faltan API-020 y el envío de MOB-014), así que el alta se envía sin `evidence_ids` y la calidad final la calcula el servidor. La fotografía se adjuntará a la misma ficha cuando la aplicación pueda enviar fotos; esta versión no lo hace ni lo promete como función disponible. No se simula la selección de una foto.
- **Propietario: el alta de un trabajador sigue bloqueada por una decisión pendiente con API-016.** `propietario_id` es obligatorio y debe ser un dueño o custodio válido del rancho, pero DOC-002 no dice cómo lo conoce una cuenta que no es dueña: `GET R/members/` solo lo lista el dueño («cada persona solo su vínculo por `me`») y el tipo Rancho de 1.6.2 enumera «identidad, nombre, localización permitida, zona y afiliación visible», sin el dueño. Lo que sí hace esta entrega:
  - El alta se ofrece por la concesión `animals.create`, sin exigir perfil de dueño.
  - Como fuente de la referencia **propone** `official_owner_id` en la respuesta de `GET R/`. Ese nombre es un atributo de `MODELO_DE_DATOS.md` (`Rancho.official_owner_id`) y OviAPI ya lo serializa, pero **no es un campo que DOC-002 publique en esa respuesta**: usarlo es una propuesta de esta entrega, no una regla del contrato.
  - Según la lectura del código de OviAPI en `testing` (no una prueba de integración), hoy ese campo solo se entrega a quien administra el rancho. Por eso **un trabajador con `animals.create` todavía no puede completar un alta contra OviAPI**: ve «Registrar animal», abre el formulario y recibe «Tu cuenta todavía no puede indicar al propietario del animal». Las pruebas del trabajador habilitado usan un servicio simulado que entrega la referencia; comprueban el contrato propuesto, no el servidor de hoy.
  - Falta que API-016 (o DOC-002) decida: entregar `official_owner_id` a quien tiene `animals.create`, definir otra fuente, o que el servidor asigne al dueño oficial cuando quien captura no es dueño. El cambio en el móvil queda aislado en `ApiAnimalService.loadOwnerReference`.
  - Con varios dueños, la referencia es la del dueño oficial; elegir a un codueño no se ofrece.
- **Progenitores externos o presuntos** (`EXTERNAL`/`PRESUMED`) no se ofrecen: dependen de las referencias externas de genealogía (MOB-012/API-018). Tampoco la certeza «verificada genéticamente», que requiere evidencia.
- **Zona horaria.** «Hoy», para rechazar fechas futuras, es la fecha del dispositivo; la zona del rancho la aplica el servidor.
- **Identificadores físicos.** `GET A/identifiers/` no se muestra: el contrato no define la forma de cada identificador en la respuesta.
- **No incluido:** genealogía de tres generaciones (MOB-012), historial, corrección de folio, completar faltantes (`A/completions/`), filtros distintos del folio y abrir la ficha de un progenitor desde la ficha.
- **Un alta en duda sin acuse cuyo reenvío recibe siempre 403 o 404 se queda en duda.** Si la consulta del acuse responde 404 y el reenvío de la misma operación recibe de forma permanente un 403 o un 404 (por ejemplo, se retiró el permiso), el alta se conserva en duda con su aviso: el contrato advierte que un 404 del acuse no prueba que el primer envío no siga en curso. Cada reintento vuelve a consultar el acuse, así que si el primer envío llegó, se aplica. El contrato no define cuándo puede darse por perdido un envío sin acuse; no se inventa un plazo. Mientras tanto el aviso se pierde solo al cerrar la aplicación (ver el punto siguiente).
- **Un acuse rechazado o en conflicto no queda en una lista de pendientes.** ADR-005 pide que en la cola «los rechazos o conflictos siguen visibles hasta resolverse». Esta alta en línea no usa la cola: al aplicar un acuse rechazado o en conflicto el alta termina, el formulario lo muestra (editable para corregir, o en solo lectura con «Volver a la lista») y, al volver, queda un aviso de una sola vez. Conservarlos visibles corresponde al alta por la cola local.
- **La corrección de un alta rechazada no se enlaza con la anterior.** ADR-005 dice que corregir un rechazo crea una operación nueva enlazada con `supersedes_operation_id`. Aquí la corrección sale con un `operation_id` nuevo y sin ese enlace: `AnimalCompra` no lo enumera y, según la lectura del código de OviAPI en `testing`, el alta no lo acepta. Queda para decidir con API-016.
- **La consulta del acuse solo ocurre cuando la persona retoma el alta.** No hay consulta automática ni esperas programadas (5, 15 y 60 segundos de ADR-005): eso corresponde al envío de la cola (MOB-020).
- **El alta en duda vive en memoria.** Si el proceso de la aplicación termina, se pierde y con ella la posibilidad de consultar su acuse. A diferencia del alta de ranchos, no se guarda en el almacén de intenciones de la cuenta (`PendingIntentStore`): su contenido son datos de un rancho, que pertenecen a la base cifrada de MOB-006 (por rancho, con autorización offline y con la purga de 4.3), y guardarla ahí es el alta por la cola local (`ANIMAL_CREATE`), que no forma parte de esta entrega. Si se pierde, hay que buscar el folio en la lista antes de capturarlo de nuevo; un segundo envío con el mismo folio lo detiene el servidor con `409 ANIMAL_FOLIO_CONFLICT`.
- **Ambigüedades del contrato resueltas sin inventar campos:** forma de `data` en `GET catalogs/` (se lee como lista de elementos; si un elemento trae `kind`, debe coincidir); tipo de `valid_from`/`valid_until` (se acepta fecha o instante); contenido de un `202` (se exige el acuse `UNDER_REVIEW`); rutas de los faltantes (`sexo`, `fecha_nacimiento`, `peso_actual_kg`, `madre`, `padre`); `etapa` nula cuando el servidor no la puede calcular; certeza de un progenitor `UNKNOWN` (se envía `DECLARED`); y la fotografía faltante, que no se declara como faltante sino que se deja al estado «Pendiente de evidencia».

## Pendientes del rancho (MOB-018)

«Cuenta y rancho» → **«Pendientes del rancho»** (`lib/features/pending_reviews/`). Parte móvil en línea de RF-06, RF-16 y RF-19 (reglas 3.5; escenarios A-11 y A-12). El detalle —rutas, tablas de resultados, dudas y pruebas— está en [docs/MOB-018.md](docs/MOB-018.md).

- **Una lista, tres cosas que no se mezclan:** fichas provisionales y fichas con fotografía pendiente (animales reales del inventario, cada uno contado una sola vez) y posibles duplicados de parto (capturas en revisión cuyas crías **no** están en el inventario y nunca se suman a las fichas).
- **Resolver un posible duplicado** (`POST R/duplicate-reviews/{id}/resolve/`): quien tiene la concesión `corrections.review` compara el primer envío con la segunda captura y decide, con motivo de 10 a 1,000 caracteres, enlazarlos como el mismo parto o admitir el segundo. El primer parto nunca se borra. En un rancho afiliado la sección explica que resuelve la asociación y no ofrece ninguna acción.
- **Completar la fotografía** (`POST files/`, ADR-006): se adjunta al registro que ya existe —la ficha, o el parto que se acaba de admitir—, con el procesador de imágenes de MOB-014. No crea otro animal ni otro parto, y después se vuelve a leer la ficha para mostrar la calidad que calculó el servidor.
- **Por concesión, no por perfil:** `animals.view` para las fichas, `corrections.review` para los duplicados, `animals.create` y `reproduction.capture` para adjuntar.
- **ADR-005:** resolver y adjuntar se guardan en el teléfono antes de enviarse (`PendingIntentStore`, entrada `review_ops`). Si quedan en duda, solo se retoman consultando su acuse; solo con 404 se reenvía la misma operación, y si la consulta falla se conservan. Un 401 o un 429 no las elimina. Al volver a la pantalla el acuse se consulta solo, sin enviar nada.
- **No cambia el esquema de SQLite** (sigue en la versión 1) y las pantallas se abren dentro de la puerta de protección de sesión de MOB-006.

Límites principales (todos en [docs/MOB-018.md](docs/MOB-018.md)):

- **Anular o consolidar una ficha errónea (A-14) no está implementado:** depende de las solicitudes de corrección de API-025 y API-026, que no existen. La lista lo dice y no ofrece la acción.
- **No hay selector de cámara ni de galería** (MOB-014 no trae un adaptador de plataforma): en la aplicación instalada adjuntar todavía no se ofrece; las pruebas inyectan un origen de prueba. Esto reemplaza, para las fichas ya registradas, lo que «Animales (MOB-010)» dice sobre la fotografía: la carga existe, el selector no.
- **La fotografía del parto de una cría ya registrada no se puede adjuntar desde su ficha:** la app no conoce el parto de una ficha (`GET R/births/` no existe en OviAPI). Con API-020 como está hoy, eso abarca a todas las fichas de «Fotografía pendiente»: la fotografía de la ficha se guarda, pero no las completa; la pantalla lo avisa antes de enviar y lo confirma al releer la ficha.
- **Las fotografías de los dos envíos de un posible duplicado no se pueden ver**, solo cuántas son.
- **Sin integración probada:** las rutas de duplicados (API-027) y de archivos (API-020) están en ramas de OviAPI sin integrar, y la consulta de acuses (API-028) no existe en `testing`. Una interfaz con datos simulados no sustituye la integración aceptada.

## Almacenamiento local

Implementa la parte de dispositivo de RF-14, RNF-02 y RNF-07 (reglas de negocio 4.2–4.4, ADR-005 y ADR-007). Código en `lib/storage/`.

### Una base cifrada por cuenta

- Cada cuenta tiene **su propio archivo** SQLite cifrado con [SQLCipher](https://www.zetetic.net/sqlcipher/) (`sqflite_sqlcipher`), en la carpeta privada de bases de datos de la app. El nombre del archivo se deriva del SHA-256 del identificador de cuenta; el identificador no aparece tal cual.
- Cada cuenta tiene **su propia clave** aleatoria de 256 bits (`Random.secure()`), guardada en el almacén seguro del sistema (`flutter_secure_storage`, que la protege con el Android Keystore). La clave nunca se guarda en SQLite, en archivos o preferencias sin cifrar, en registros ni en mensajes.
- Al abrir, la base comprueba en su tabla `meta` a qué cuenta pertenece. Si no coincide, **no se abre** (tampoco se borra ni se mezcla).
- Al cerrar sesión o cambiar de cuenta, `LocalStoreController` deja de exponer de inmediato la base anterior, la cierra y suelta su referencia; después abre la de la cuenta nueva. Los datos de la cuenta anterior quedan cifrados en su archivo y reaparecen intactos cuando esa cuenta vuelve. Cambiar de rancho dentro de la misma cuenta no reabre nada.
- Si la cuenta cambia mientras una apertura sigue en curso, esa apertura se cierra al terminar y nunca se expone.

### Tablas (esquema 3)

| Tabla | Para qué sirve |
|---|---|
| `meta` | Cuenta dueña del archivo y fecha de creación. No cambia entre versiones. |
| `operations` | Cola de capturas confirmadas en el teléfono (ADR-005): `operation_id`, rancho, dispositivo, tipo, recurso, `base_version`, fecha efectiva, autorización, contexto de captura, contenido y estado (`ON_DEVICE`, `SENDING`, `CONFIRMED`, `EVIDENCE_PENDING`, `UNDER_REVIEW`, `CONFLICT`, `REJECTED`). |
| `receipts` | Acuses del servidor, uno por operación. Se guardan en la misma transacción que el cambio de estado. |
| `drafts` | Borradores que la persona aún no confirma. No son cola: eliminarlos es una acción explícita. |
| `download_packages` / `download_records` | Copias de consulta (ADR-007): un paquete en preparación (`STAGING`) y, a lo sumo, uno activo (`ACTIVE`) por rancho. |
| `capture_intents` | Identidad estable del borrador y la operación promovida. |
| `delivery_photos` | Identidad, huella y bytes cifrados de cada foto declarada, con el acuse de su propia carga. |
| `delivery_metadata` / `withdrawn_grants` | Mapa de identidades autorizado y marca durable de las autorizaciones retiradas. |

Reglas que el código y la propia base hacen cumplir:

- Todo registro lleva `ranch_id` y **toda consulta exige el rancho**: un identificador de otro rancho se trata igual que uno inexistente. La única lectura de toda la cuenta son los conteos de pendientes por rancho (4.4).
- Un `operation_id` repetido se rechaza sin sobrescribir la operación guardada.
- **No existe forma de borrar una operación sin confirmar**: un disparador de la base lo impide incluso con SQL directo. La única purga retira operaciones `CONFIRMED` con acuse `CONFIRMED`. Rechazos y conflictos se conservan.
- Activar un paquete de consulta reemplaza el anterior del mismo rancho en una transacción; si falla, se conserva el anterior. Retirar copias de consulta no toca cola, acuses ni borradores.
- Instantes en UTC con formato RFC 3339; JSON guardado como texto; llaves foráneas activas en cada apertura.

### Migraciones

`lib/storage/schema.dart` tiene la lista ordenada `schemaMigrations`; la posición `i` lleva el esquema a la versión `i + 1`. Al abrir, `runMigrations` lee `PRAGMA user_version` y aplica **todas** las pendientes, junto con el nuevo `user_version`, en **una sola transacción**.

- Si una migración falla, se revierte todo y la base queda exactamente como estaba, con sus pendientes. La app muestra el aviso de fallo; no borra ni recrea el archivo.
- Si la base es de una versión **más nueva** que la app (por ejemplo, tras instalar una versión anterior), se rechaza sin modificarla y se pide actualizar OviApp.

**Cómo agregar una migración:**

1. Escribe una función `Future<void> _migrateV2(Transaction txn)` en `schema.dart` que use solo `txn` (nunca la base directamente) y solo cambios que conserven datos: `CREATE TABLE`, `ALTER TABLE ... ADD COLUMN`, índices o copias de datos dentro de la misma transacción. No borres ni recrees tablas con datos.
2. Agrégala **al final**: `const schemaMigrations = [Migration(1, _createV1), Migration(2, _migrateV2)];`. Nunca edites ni reordenes una migración ya publicada.
3. No cambies la tabla `meta`: se lee antes de migrar para verificar la cuenta.
4. Agrega una prueba en `test/storage/migrations_test.dart` que parta de una base v1 con pendientes y compruebe que, después de migrar, siguen íntegros.
5. Corre `flutter test` y, si la migración toca algo del dispositivo, la prueba de integración.

### Si algo falla al abrir

El estado pasa a fallo y en todas las pantallas aparece un aviso persistente con icono y texto: qué pasó, que **lo pendiente no se borró** y qué hacer (actualizar la app o contactar a soporte, y no desinstalarla). No hay botón para «reintentar borrando». Los fallos son tipados (`MigrationFailed`, `SchemaNewerThanApp`, `AccountMismatch`, `KeyUnavailable`, `OpenFailed`).

Si un archivo existe pero el almacén seguro no entrega su clave, **no se genera otra clave** (dejaría los datos ilegibles para siempre): se informa el fallo y el archivo no se toca. Por la misma razón el almacén seguro se configura con `resetOnError: false`; su valor por omisión borraría todas las claves ante un error de descifrado. Se comprobó en el código de `sqlcipher-android` 4.10.0 que su manejador de corrupción no borra archivos cifrados, y la prueba en emulador verifica que abrir con una clave incorrecta deja el archivo intacto.

### Sin copias de seguridad

El manifiesto principal desactiva la copia de seguridad y la transferencia entre dispositivos (`allowBackup="false"` y `fullBackupContent="false"` para Android 10 y 11; `dataExtractionRules` en `res/xml/data_extraction_rules.xml` excluye todo para Android 12 o posterior). Las claves del Keystore no viajan con una copia, así que restaurar las bases en otro teléfono solo produciría archivos ilegibles, y la cola de una cuenta no debe salir del teléfono.

**Consecuencia que debe advertirse a quien use la app:** desinstalar OviApp, borrar sus datos, restablecer o perder el teléfono **pierde lo que aún no se sincronizó**. No hay copia de respaldo local de los pendientes (reglas de negocio 4.3).

### Límites honestos

- No protege contra un teléfono con root, con el cargador de arranque desbloqueado o con malware con privilegios: quien controle el sistema puede leer la memoria de la app o pedir la clave al Keystore como si fuera ella.
- Mientras una cuenta tiene sesión, su base está abierta y la clave está en la memoria del proceso.
- Al cerrar sesión **la clave permanece en el almacén seguro** para que la misma cuenta recupere sus pendientes al volver; otra cuenta no puede usarla porque su archivo, su clave y la verificación de cuenta son distintos. Hoy no hay bloqueo local (PIN o biometría) que impida a alguien con el teléfono desbloqueado iniciar sesión como esa cuenta: eso depende del inicio de sesión y del bloqueo local, que siguen pendientes.
- Las pruebas del equipo usan SQLite sin cifrado; el cifrado real solo se comprueba con la prueba en dispositivo.
- La retirada de copias por revocación de permisos, la purga tras acuse de entrega restringida y la autorización offline son de issues posteriores.

Una interfaz con datos simulados no sustituye la integración aceptada con OviAPI.

## Sincronización de la cola

MOB-020 agrega el envío de la cola de capturas (RF-14, reglas 4.4 y ADR-005). El detalle, los límites y lo que falta para que funcione contra un servidor están en [docs/MOB-020.md](docs/MOB-020.md).

- **Destino «Sincronización»** en el área operativa, detrás del bloqueo local: totales del rancho activo por estado, cada registro con su estado (En dispositivo, Enviando, Confirmado, Pendiente de evidencia, En revisión, Conflicto o Rechazado), su motivo y su siguiente paso, y las acciones «Sincronizar ahora» y «Reintentar».
- **Motor** (`lib/sync/queue_sync_engine.dart`): entrega a `POST /api/v1/sync/operations/` una operación a la vez, en orden de captura, siempre con el mismo `operation_id` y el mismo contenido, y guarda el acuse en la cola antes de seguir. No borra operaciones.
- **Consulta antes de reenviar.** Lo que ya salió y no tiene acuse guardado se consulta primero (`GET sync/operations/{operation_id}/`): si hay acuse se aplica, con 404 se reenvía la misma operación y, si la consulta falla, se conserva y se espera. Cada envío se anota antes de salir en el almacén seguro (`lib/sync/sync_ledger.dart`) y, además, el primer envío sin anotación de cada arranque se consulta antes de salir, así que la regla vale también tras cerrar la app a media entrega (los casos que no cubre están en «Límites» de `docs/MOB-020.md`).
- **Reintentos** a los 5, 15 y 60 segundos y después cada 5 minutos con variación. Un `Retry-After` mayor en un 429 o un 503 se respeta sin recortarlo, también si la app se desbloquea antes. Un acceso vencido, una denegación, una validación, un conflicto o un rechazo no se reintentan solos.
- **Solo en primer plano.** Trabaja con la app abierta, desbloqueada y con rancho activo; lo pendiente de otra cuenta, de otro rancho o de una sección sin permiso no se muestra ni se envía.

Hoy la pantalla lee la cola, pero **no se entrega ninguna captura**: el almacenamiento que abre la app todavía no permite guardar acuses (el motor lo detecta y no envía), OviAPI no tiene las rutas de `sync/operations/`, no hay sesión real y ningún módulo de captura encola. Las pruebas usan la cola real en SQLite y un servidor simulado (`flutter test test/sync`).

## Preparar el equipo

Instala [Flutter 3.50.0](https://docs.flutter.dev/install/archive) y agrega su carpeta bin al PATH. Dart viene incluido en ese SDK. Comprueba:

```powershell
flutter --version
flutter doctor
```

Para Android necesitas Android Studio, Android SDK y un teléfono Android 10 o posterior con depuración USB, o un emulador. Completa las licencias cuando corresponda:

```powershell
flutter doctor --android-licenses
```

La compilación de iOS requiere macOS, Xcode y las herramientas que indique flutter doctor. No se puede generar un IPA desde Windows. Referencia: [instalación y plataformas de Flutter](https://docs.flutter.dev/install).

## Instalar y ejecutar

Desde la raíz del repositorio:

```powershell
flutter pub get
flutter devices
flutter run -d <id-del-dispositivo>
```

Sustituye <id-del-dispositivo> por el identificador que muestre flutter devices. No necesitas ejecutar flutter create otra vez ni crear un segundo proyecto dentro de este.

### Conectar con OviAPI

La dirección del servidor se indica al compilar con `--dart-define=OVIAPI_BASE_URL=<url>`. Para el emulador de Android contra OviAPI en el mismo equipo (puerto 8000):

```powershell
flutter run --dart-define=OVIAPI_BASE_URL=http://10.0.2.2:8000
```

`10.0.2.2` es la dirección con la que el emulador llega al equipo anfitrión. Reglas de la dirección:

- Debe ser una URL absoluta. Se normaliza para que las rutas se resuelvan bajo `/api/v1/` con barra final; `http://10.0.2.2:8000`, `http://10.0.2.2:8000/api/v1` y `http://10.0.2.2:8000/api/v1/` son equivalentes.
- `http` sin cifrar solo se acepta hacia `localhost`, `127.0.0.1` y `10.0.2.2`. **Cualquier otro host requiere `https`**; por ejemplo, un teléfono físico en la red local debe usar una dirección https.
- No se aceptan usuario/contraseña, parámetros de consulta ni fragmentos en la URL.

**`--dart-define` no es lugar para secretos.** El valor queda dentro del binario de la aplicación y cualquiera que tenga el APK puede leerlo. Úsalo solo para la dirección pública del servidor; nunca para tokens, claves ni credenciales.

La versión vigente de las condiciones de afiliación también se indica al compilar, con `--dart-define=OVIAPP_AFFILIATION_TERMS_VERSION=<versión>` (1 a 32 caracteres; debe ser la que el servidor tiene en `AFFILIATION_TERMS_VERSION`). No es un secreto. Sin ella, «Solicitar afiliación» lo avisa y no envía nada; el resto de la aplicación funciona igual (ver «Afiliación»).

Sin `--dart-define`, o con una dirección no válida, la aplicación funciona igual, no hace solicitudes y en Inicio indica que el servidor no está configurado o que su dirección no es válida.

La comprobación usa `GET /api/v1/health/` con el envoltorio de ADR-001. Si el servidor no expone esa ruta con el contrato (por ejemplo, una versión de OviAPI que solo tiene `/api/health/` sin envoltorio), la aplicación lo informa como respuesta no reconocida, no como conexión disponible.

### http en claro durante la depuración en Android

Desde Android 9 (API 28) el sistema bloquea el tráfico http sin cifrar por defecto. Para poder llegar a OviAPI local en depuración, `android/app/src/debug/AndroidManifest.xml` aplica `android/app/src/debug/res/xml/network_security_config.xml`, que permite http **solo** hacia `10.0.2.2`, `localhost` y `127.0.0.1`. Esos archivos solo forman parte de las compilaciones debug; profile y release usan el manifiesto principal y siguen exigiendo https. Se comprobó en emulador con un APK de depuración: la aplicación llegó por http a OviAPI en `10.0.2.2:8000`.

OviAPI rechaza los hosts que no están en su lista: para usarlo desde el emulador, agrega `10.0.2.2` a `DJANGO_ALLOWED_HOSTS` en el `.env` de OviAPI. Si falta, el servidor responde con error y la aplicación lo muestra como fallo de conexión.

## Comprobaciones

Una sola orden corre formato, análisis y pruebas de host, sin teléfono ni SDK de Android, y termina con una tabla de resultados:

```powershell
dart run tool/verificar.dart
```

Con `--dispositivo <serial>` agrega las pruebas de integración y el ensayo de cierre y reinicio en un teléfono o emulador; con `--apk`, la compilación del APK de depuración. Las mismas comprobaciones corren en GitHub en cada Pull Request hacia `testing` o `main` (`.github/workflows/verificaciones.yml`). El detalle, la evidencia registrada, los dispositivos ensayados y los datos que hay que reunir para reproducir un fallo están en [docs/VERIFICACIONES.md](docs/VERIFICACIONES.md).

Los pasos sueltos equivalentes son:

```powershell
dart format --output=none --set-exit-if-changed lib test integration_test tool
flutter analyze
flutter test
```

Las pruebas del almacenamiento local (`test/storage/`) corren en el equipo con `sqflite_common_ffi` (SQLite sin cifrado) y dobles del almacén de claves; no necesitan teléfono. Cubren migraciones (incluida una v2 que falla a la mitad sin perder pendientes), separación por rancho y por cuenta (A-22), cola y acuses, descargas, el controlador, y la resistencia a reintentos y cierres abruptos (20 intentos de la misma operación dejan una sola; una transacción cortada no deja operaciones a medias).

### Prueba del almacenamiento en dispositivo

`integration_test/local_store_device_test.dart` usa las implementaciones **reales** (SQLCipher y el almacén seguro de Android) y comprueba: que la base de una cuenta se crea, guarda y relee tras cerrar; que el archivo en disco no empieza con `SQLite format 3` ni contiene el texto guardado; que una clave incorrecta no lo abre ni lo borra; que la clave está en el almacén seguro y no en la base; y que otra cuenta obtiene archivo y clave distintos sin ver nada de la primera. Al terminar borra sus archivos y claves ficticios.

`integration_test/account_switch_persistence_test.dart` comprueba, también con las implementaciones reales, la persistencia y el cambio de cuenta: lo que una cuenta encola y guarda en dos ranchos no lo ve otra cuenta en el mismo teléfono, y sigue íntegro al volver.

Las pruebas en dispositivo instalan un APK con el identificador de la aplicación y lo desinstalan al terminar, con sus datos locales. `dart run tool/verificar.dart --dispositivo <serial>` comprueba antes si OviApp ya está instalada y, si lo está, se detiene sin tocar nada salvo que indiques `--permitir-desinstalar`. La orden directa de abajo **no tiene esa protección**: no la corras en un teléfono con capturas sin sincronizar.

```powershell
$env:JAVA_TOOL_OPTIONS = '-Djdk.net.unixdomain.tmpdir=C:\src\tmp'
flutter test integration_test -d emulator-5554
```

### Ensayo de cierre y reinicio durante una captura

`tool/ensayo_reinicio.dart` instala una herramienta de pruebas que guarda un borrador y encola operaciones sin parar en la base cifrada real, mata el proceso con `am force-stop` en plena captura y, al relanzarla, comprueba que nada de lo guardado se perdió, se duplicó o quedó a medias. Deja la evidencia, con las condiciones del dispositivo, en `build/evidencia/`:

```powershell
dart run tool/ensayo_reinicio.dart --dispositivo emulator-5554
```

Si la aplicación ya está instalada en ese dispositivo el ensayo se niega a correr, porque al terminar desinstala el paquete; `--permitir-desinstalar` lo autoriza y borra los datos locales de esa instalación. El 19 de noviembre de 2026 pasó en emulador con Android 17, en debug y en release. Opciones, resultados y límites: [docs/VERIFICACIONES.md](docs/VERIFICACIONES.md).

### Compilación

Con Android configurado, un APK de desarrollo se genera con:

```powershell
flutter build apk --debug
```

No hay firma de publicación configurada. Los identificadores com.oviapp.ovimobile son de desarrollo y deben confirmarse antes de publicar en tiendas.

Si Gradle falla en Windows con `java.io.IOException: Unable to establish loopback connection`, el JDK no pudo crear sus sockets en la carpeta temporal del usuario. Indícale una carpeta de ruta corta y sin espacios antes de compilar:

```powershell
New-Item -ItemType Directory -Force C:\src\tmp | Out-Null
$env:JAVA_TOOL_OPTIONS = '-Djdk.net.unixdomain.tmpdir=C:\src\tmp'
flutter build apk --debug
```

### Ensayo en emulador

El 19 de noviembre de 2026 se instaló el APK de depuración en un emulador «Medium Phone» con Android 17 (API 37), ajustado a 360 dp de ancho (`adb shell wm density 480`), contra OviAPI local de la rama `feature/frida_api003`:

- Inicio muestra «Conexión disponible» con el servidor arriba y el aviso con «Reintentar» con el servidor detenido; al reiniciarlo y pulsar «Reintentar» vuelve a «Conexión disponible».
- La barra de contexto sigue visible al cambiar entre Inicio y Cuenta y rancho.
- Con el tamaño de letra del sistema al 200 % (`adb shell settings put system font_scale 2.0`) no hay desbordes y ambas pestañas siguen alcanzables.
- El árbol de accesibilidad expone los textos de la barra de contexto, los avisos y las pestañas en español («Pestaña 1 de 2»); «Reintentar» mide 131 × 48 dp.

No se ha probado en un teléfono físico ni en otras versiones de Android; el mínimo declarado sigue siendo Android 10 (API 29). La tabla de dispositivos ensayados está en [docs/VERIFICACIONES.md](docs/VERIFICACIONES.md).

### Comprobación contra un OviAPI real

`test/integration/oviapi_health_test.dart` usa el mismo cliente y lector del contrato que la aplicación, sin simulaciones. Se omite por defecto; para ejecutarla, levanta OviAPI e indica su dirección:

```powershell
$env:OVIAPI_TEST_BASE_URL = 'http://localhost:8000'
flutter test test/integration/oviapi_health_test.dart
```

Pasa si `GET /api/v1/health/` responde con el envoltorio de ADR-001 y falla si el servidor responde fuera de contrato o no responde.

### Pantalla de 360 px y escalado de texto

La compatibilidad con pantallas pequeñas y texto grande (RNF-01 y RNF-09) se comprueba de forma repetible con **pruebas de widgets**, además del ensayo en emulador descrito arriba. `test/widgets/layout_accessibility_test.dart` fija una superficie de 360 × 640 px lógicos y, para escalas de texto 1.0, 1.3 y 2.0, sin sesión y con sesión de nombres largos, en «Inicio» y «Cuenta y rancho»:

- verifica que no haya excepciones de diseño, como desbordes de `RenderFlex`;
- verifica que la navegación, «Reintentar» y la selección de rancho sigan alcanzables y se puedan tocar, desplazando el contenido cuando haga falta;
- aplica las guías de `flutter_test`: `androidTapTargetGuideline` (48 × 48), `labeledTapTargetGuideline` y `textContrastGuideline` (4.5:1).

Para repetir solo esas pruebas:

```powershell
flutter test test/widgets/layout_accessibility_test.dart
```

`test/widgets/animal_layout_accessibility_test.dart` aplica las mismas comprobaciones a «Animales»: la lista con un alta en duda, el formulario «Registrar animal» con todos sus errores, el alta de un trabajador en un rancho de nombre largo (confirmación del propietario, datos enviados y aviso de consulta del acuse fallida), el aviso de referencia del propietario no entregada y la ficha con faltantes y edad aproximada, a 360 × 640 y escalas 1.0, 1.3 y 2.0.

La barra de navegación y la barra de título de Material limitan por diseño el crecimiento de sus etiquetas con escalas grandes; el contenido de cada sección sí crece y se desplaza.

## Estructura

```text
lib/main.dart                   Arranque: lee la configuración y crea OviApp
lib/main_dev.dart               Alias de la entrada principal
lib/app.dart                    OviApp, tema y composición de dependencias
lib/auth/                       Formularios, interfaces de servicio y simulador
                                de desarrollo (MOB-004)
lib/config/api_config.dart      Dirección de OviAPI (--dart-define) y validación
lib/api/                        Cliente HTTP, lector del contrato, resultados,
                                consulta de acuses, mensajes al usuario y
                                estado de conexión
lib/session/                    Cuenta, ranchos, vínculos y SessionController
lib/storage/                    Almacenamiento local: apertura cifrada por
                                cuenta, esquema y migraciones, cola y acuses,
                                borradores, descargas, LocalStoreController y
                                almacén de intenciones en línea pendientes
lib/navigation/                 AppShell, área de cuenta sin vínculos, barra de
                                contexto y lista de destinos
lib/ranches/                    Alta de ranchos: modelos y validación, puerto
                                RanchService, conexión con OviAPI, formulario,
                                altas sin resultado conocido por cuenta y
                                avisos de un solo uso del cambio de rancho
lib/features/animals/           Animales (MOB-010): validación, modelos y
                                catálogos, borrador del alta, puerto
                                AnimalService, conexión con OviAPI, altas en
                                duda, lista, ficha y alta
lib/features/health/            Sanidad (MOB-025): modelos y validación, puerto
                                HealthService, conexión con OviAPI, capturas
                                pendientes, formulario, revisión y «Sanidad»
lib/pages/                      Inicio y Cuenta y rancho
lib/ui/status_views.dart        Avisos de carga, error, vacío y encabezados
lib/ui/local_store_notice.dart  Aviso de fallo del almacenamiento local
test/support/fixtures.dart      Datos sintéticos y utilidades de prueba
test/support/storage_fakes.dart Dobles del almacenamiento (SQLite sin cifrar)
test/support/animal_fakes.dart  Doble del servicio de animales y datos sintéticos
test/support/ranch_fakes.dart   Dobles del servicio de ranchos, incluido un
                                servidor ficticio con registro de operaciones
test/support/pending_intent_fakes.dart
                                Doble en memoria del almacén de intenciones
test/support/affiliation_fakes.dart
                                Doble del servicio de afiliación y datos
                                ficticios
test/config/                    Pruebas de configuración
test/api/                       Pruebas del cliente, del lector del contrato y
                                de la consulta de acuses
test/session/                   Pruebas del contexto de cuenta y rancho y del
                                área de cuenta sin vínculos
test/ranches/                   Pruebas de los modelos de rancho, de la
                                conexión con OviAPI (respuestas simuladas),
                                de las altas en duda, de la consulta del acuse
                                antes de reenviar, de su conservación entre
                                reinicios y de los avisos
test/features/animals/          Pruebas de validación, modelos, borrador,
                                conexión con OviAPI (respuestas simuladas),
                                altas en duda de MOB-010 y consulta de su
                                acuse antes de reenviar
test/features/health/           Pruebas de MOB-025: validación, contenido del
                                contrato, respuestas simuladas de OviAPI y
                                acuse antes de reenviar
test/storage/                   Pruebas de migraciones, repositorios,
                                separación por cuenta, controlador y
                                resistencia a reintentos y cierres abruptos
test/widgets/                   Pruebas de navegación, conexión, 360 px,
                                accesibilidad, aviso de almacenamiento, primer
                                rancho desde el arranque, reinicio con un alta
                                en duda y afiliación (estado, concesiones,
                                solicitud, baja y resultado desconocido)
test/integration/               Comprobación opcional contra un OviAPI real
test/app_test.dart              Prueba de arranque
test/auth_test.dart             Pruebas de acceso y verificación simulados
integration_test/               Pruebas en dispositivo: almacenamiento cifrado,
                                persistencia y cambio de cuenta
tool/verificar.dart             Una sola orden para todas las comprobaciones
tool/ensayo_reinicio.dart       Ensayo de cierre y reinicio en dispositivo
tool/restart_rehearsal/         Herramienta de pruebas que usa el ensayo; no es
                                parte de la aplicación
tool/src/environment.dart       Localiza Flutter y adb, y ejecuta procesos
tool/src/device_guard.dart      Protección compartida: no tocar un dispositivo
                                que ya tiene OviApp sin autorización
docs/VERIFICACIONES.md          Comprobaciones, evidencia y dispositivos ensayados
docs/MOB-008.md                 Personas, invitaciones y permisos: reglas,
                                rutas, diferencias con el contrato y límites
docs/evidencia/                 Evidencia conservada de los ensayos
.github/workflows/              Verificación automática en cada Pull Request
android/                        Proyecto nativo, Android 10+, wrappers de Gradle,
                                sin copias de seguridad
ios/                            Proyecto nativo de iOS
pubspec.yaml                    Dependencias y versión de la aplicación
pubspec.lock                    Dependencias resueltas; conservar en Git
```

Dependencias de la aplicación: `material_ui`, `http`, `path` y `crypto` (paquetes oficiales de dart.dev), `sqflite_sqlcipher` (SQLite cifrado con SQLCipher) y `flutter_secure_storage` (almacén seguro del sistema). Solo para pruebas: `sqflite_common_ffi` e `integration_test`. No se usa un gestor de estado externo: el estado vive en `ChangeNotifier` y se comparte con `InheritedNotifier`.

Se mantiene material_ui, usado por la plantilla oficial de esta versión de Flutter. No mezcles tipos de material_ui con los del antiguo flutter/material.dart. Referencia: [migración de los componentes Material](https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui).

## Integración y colaboración

El móvil consume [OviAPI](https://github.com/OviApp-UAG/OviAPI) por HTTPS bajo `/api/v1/`, con los contratos de [OviDocs](https://github.com/OviApp-UAG/OviDocs/blob/main/arquitectura/CONTRATOS_API.md). El almacenamiento local sigue las reglas de cola, permisos y acuses del [SRS de OviDocs](https://github.com/OviApp-UAG/OviDocs/blob/main/requerimientos/REQUERIMIENTOS.md). Por ahora ninguna pantalla guarda datos en él y la aplicación solo consulta la disponibilidad del servidor.

Las claves, rutas locales, cachés y firmas quedan excluidas de Git. Conserva pubspec.lock, .metadata y los wrappers de Gradle. Trabaja en una rama por cambio y abre un PR hacia testing conforme al flujo del equipo.
