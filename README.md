# OviMobile

Aplicación móvil de OviApp para productores, trabajadores y veterinarios autorizados. Base generada con **Flutter 3.50.0 y Dart 3.14.0**, con proyectos nativos de Android e iOS.

## Qué incluye

- Inicio de sesión y registro con el logo de OviApp, validación de campos y control para mostrar u ocultar la contraseña.
- Navegación del área operativa con dos secciones: **Inicio** y **Cuenta y rancho**. Se muestra cuando hay una sesión activa con al menos un vínculo y la puerta de protección de sesión la admite.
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
- Consulta del acuse de una operación (`GET /api/v1/sync/operations/{operation_id}/`, ADR-005) en `lib/api/operation_receipts.dart`. Es un puerto común para las escrituras en línea con `operation_id`; lo usan el alta de ranchos y las solicitudes de afiliación y de baja antes de reenviar una escritura en duda.
- Afiliación del rancho activo (RF-02, RF-03): estado, fechas, datos compartidos e historial, solicitud de afiliación a una asociación y solicitud de baja, con las acciones habilitadas por concesión. Ver «Afiliación» para sus límites: el servidor (API-013) todavía no está en `testing`.

Las entradas `lib/main.dart` y `lib/main_dev.dart` abren la pantalla de acceso, que incluye **Registrarme**. Los formularios validan los datos y muestran el aviso de indisponibilidad al intentar continuar mientras se integra OviAPI. El registro con cuentas reales requiere el aviso de privacidad versionado y la verificación del correo y teléfono.

## Qué sigue sin implementarse

- Integración de inicio de sesión, renovación y cierre de sesión con OviAPI. El cliente tiene un punto de extensión para el encabezado `Authorization` (`AccessTokenProvider`).
- Consulta de `auth/me/` y `ranches/` para llenar el contexto de cuenta y rancho con datos reales.
- Sincronización: envío de la cola, reintentos automáticos con espera y el estado «Enviando» (ADR-005). Hoy la cola guarda y conserva, pero nada la envía. La consulta de acuses ya existe como cliente (`lib/api/operation_receipts.dart`) y la usa el alta de ranchos, que es una escritura en línea; la cola de capturas offline todavía no.
- Descarga real de paquetes de consulta (ADR-007): existe dónde guardarlos y cómo activarlos, pero no se descargan.
- Autorización offline de 7 días, contraste de reloj y bloqueo por vencimiento (4.3).
- Bloqueo local con PIN o biometría y recuperación de borradores en pantalla.
- Captura de animales, partos, pesos y demás eventos.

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

## Afiliación

«Cuenta y rancho» ofrece «Ver afiliación del rancho» para el rancho activo cuando hay servidor configurado (MOB-009; RF-02, RF-03 y RF-07; reglas de negocio 2.4, 3.4 y 7.1; A-02 y A-15). La afiliación es independiente de crear el rancho: el alta de ranchos no la pide y el rancho opera igual con o sin ella.

Todo es en línea. La afiliación no entra en la cola offline (`CONTRATOS_API.md` 1.6.13) y esta entrega no toca el esquema de SQLite ni agrega migraciones.

### Qué muestra

La pantalla (`lib/affiliations/affiliation_page.dart`) lee el historial con `GET ranches/{ranch_id}/affiliations/` y, como apoyo, los nombres del directorio con `GET associations/`. Nunca muestra identificadores.

| Estado del servidor | Cómo se muestra | Fechas |
|---|---|---|
| Sin afiliaciones | «Este rancho no está afiliado a ninguna asociación» y que opera igual | — |
| `PENDING` | «Solicitud pendiente»: el expediente se comparte solo si la asociación acepta; el rancho opera igual | Solicitada |
| `REJECTED` | «Solicitud no aceptada», en el historial; no se compartió nada y se puede pedir otra | Solicitada |
| `ACTIVE` | «Afiliación activa», con lo que se comparte y la regla de nacimientos | Solicitada, activa desde |
| `WITHDRAWAL_PENDING` | «Salida en curso»: la afiliación sigue vigente hasta que la asociación confirme o venza el plazo; la compartición opcional ya se detuvo. No se muestra como terminada ni como afiliación normal | Baja solicitada, fecha límite (`withdrawal_due_at`) |
| `ENDED` | «Afiliación terminada», en el historial, con el alcance del expediente congelado | Terminó |
| Otro código | «Estado que esta versión no reconoce», en «Estado actual»; nunca se trata como afiliación vigente ni se manda al historial | Las que vengan |

- **Datos compartidos.** Cada afiliación lista sus secciones (`shared_sections`) con nombre en español: identificación, inventario, nacimientos, filiación y trámites (el expediente institucional de toda afiliación) y, solo si se concedieron, consulta clínica y finanzas. Un código que la aplicación no conoce se anuncia como sección no reconocida; no se oculta.
- **Fechas.** Se muestran en la hora del centro de México (UTC−6 fijo), que es la zona en la que el servidor cuenta los 5 días hábiles de la baja; la pantalla lo aclara. La aplicación no decide por su reloj si una baja ya venció: muestra el estado que entrega el servidor.
- **Explicaciones siempre a la vista** (`lib/affiliations/affiliation_texts.dart`), tomadas de las reglas de negocio: una solicitud pendiente o no aceptada no impide operar; la afiliación no da acceso a los veterinarios de la asociación (cada uno necesita la invitación de un dueño); mientras la afiliación está activa, los nacimientos registrados durante ella se corrigen con una solicitud a la asociación y los anteriores conservan su edición directa; al salir se recupera la edición directa, la asociación deja de recibir hechos nuevos y conserva solo el expediente congelado; el rancho y sus animales no se eliminan.
- **Historial completo.** Lee todas las páginas (50 por página, tope de 5); si hubiera más, lo dice.
- Si el servidor niega la consulta (403), la pantalla lo dice y no ofrece acciones. La aplicación no decide por perfil quién puede ver la afiliación: pregunta y muestra la respuesta.

### Acciones por concesión

Las acciones se habilitan con las concesiones del vínculo activo (`RanchMembership.permissions`), nunca con el perfil (ADR-004):

| Acción | Concesión | Además |
|---|---|---|
| «Solicitar afiliación» | `affiliation.request` | El rancho no tiene una afiliación `ACTIVE` ni `WITHDRAWAL_PENDING` |
| «Solicitar la baja» | `affiliation.request_withdrawal` | Sobre la afiliación `ACTIVE` |

Quien tiene la concesión ve el botón, sea cual sea su perfil; quien no la tiene ve por qué («Tu cuenta no tiene la concesión…»). El servidor decide siempre: un 403 se muestra con el mensaje del catálogo y no deja nada pendiente (ver «Límites de esta entrega»: API-013 exige además ser dueño).

### Solicitar afiliación

`lib/affiliations/request_affiliation_page.dart`, con `POST ranches/{ranch_id}/affiliations/`:

- **Asociación.** Se elige del directorio (`GET associations/`, con búsqueda por `nombre` de 2 a 120 caracteres y «Ver más asociaciones»). Una asociación con la que el rancho ya tiene una solicitud pendiente no se puede elegir.
- **Datos que se comparten.** Lista el expediente institucional y ofrece las dos secciones opcionales sin marcar. Antes del botón, la pantalla dice exactamente a quién se pide y qué se comparte; eso mismo es lo que viaja en `shared_sections`.
- **Condiciones.** Muestra la versión (`terms_version`) y una casilla sin marcar. Sin aceptarla no se envía. Sin versión configurada (ver «Conectar con OviAPI») la pantalla lo avisa y el botón queda deshabilitado.
- Nada viene preseleccionado: ni la asociación, ni las secciones opcionales, ni la aceptación.
- Un rechazo de los datos (`400 VALIDATION_ERROR`) se muestra en el formulario, junto a su campo, y el envío siguiente es otra operación. Cualquier otro resultado regresa a la pantalla de afiliación, que lo muestra y vuelve a consultar el historial.

### Solicitar la baja

`lib/affiliations/withdraw_affiliation_page.dart`, con `POST ranches/{ranch_id}/affiliations/{affiliation_id}/withdraw/`:

- Explica antes de pedir el motivo: la baja se registra de inmediato, detiene la compartición opcional (y dice cuál se comparte hoy), surte efecto al confirmarla la asociación o a los 5 días hábiles, cierra los trámites pendientes y deja a la asociación solo el expediente congelado.
- Pide el motivo (10 a 1,000 caracteres Unicode, recortado) y una confirmación. Envía `operation_id`, `base_version` (la versión de la afiliación que la persona vio) y `motivo`.
- `202` es «Solicitud de baja registrada»: la afiliación pasa a «Salida en curso» con su fecha límite. `200` (la repetición cuando la salida ya surtió efecto) es «La baja ya surtió efecto».
- `409 VERSION_CONFLICT` y `409 STATE_CONFLICT` (por ejemplo, otro dueño ya la pidió) regresan a la pantalla de afiliación con su aviso y vuelven a consultar; no se reenvía la misma solicitud.

### Resultado desconocido (ADR-005)

Las dos escrituras llevan `operation_id` y siguen la misma regla que el alta de ranchos, en `PendingAffiliationWrites` (`lib/affiliations/pending_affiliation_writes.dart`), fuera de los formularios y **por cuenta y rancho**:

- La intención (identificador y contenido congelado) se guarda en el teléfono **antes** de enviar, ya marcada como en duda, y solo se retira con un resultado final. Si no se puede guardar, no se envía nada.
- Mientras exista una escritura sin resultado en un rancho, no se puede iniciar otra en él: la pantalla de afiliación muestra un aviso persistente con una sola acción.
- **Una escritura en duda nunca se reenvía sin consultar antes su acuse** (`GET sync/operations/{operation_id}/`):

  | Respuesta de la consulta | Qué hace la aplicación |
  |---|---|
  | 200 con acuse `CONFIRMED` o `EVIDENCE_PENDING` | Aplica: la solicitud de afiliación quedó registrada; la baja ya surtió efecto. No envía nada |
  | 200 con acuse `UNDER_REVIEW` | Aplica: quedó registrada (en la baja, la salida espera). No envía nada |
  | 200 con acuse `REJECTED` o `CONFLICT` | Aplica: muestra el rechazo o el conflicto y termina. No envía nada |
  | `404 NOT_FOUND` | Solo entonces reenvía la misma operación, con el mismo identificador y el mismo contenido |
  | Sin conexión, tiempo agotado, 401, 429, 5xx, otro 4xx o respuesta fuera de contrato | Conserva la escritura, no envía nada y avisa que no se pudo consultar |

- Qué hace la respuesta de un envío:

  | Respuesta | Primer envío | Reenvío de una escritura en duda (tras 404 del acuse) |
  |---|---|---|
  | 201, 202 o 200 | termina | termina |
  | `400 VALIDATION_ERROR`, `409 IDEMPOTENCY_CONFLICT` | termina | termina |
  | 409 de estado o versión con `meta.receipt` de esa operación | termina | termina |
  | 409 de estado o versión sin acuse, 403, 404 y otros 4xx | termina | se conserva en duda |
  | 401, 429 | se conserva, sin duda | se conserva |
  | 5xx, sin conexión, tiempo agotado, fuera de contrato | se conserva y queda en duda | se conserva |

- **Al volver, el acuse se consulta solo**, una vez: si la aplicación se cerró con un envío en vuelo, al abrir la afiliación de ese rancho se consulta su acuse sin que la persona lo pida. Si dice que el servidor la registró, se aplica; si no hay acuse, hay un rechazo o un conflicto, o la consulta falla, la escritura sigue en duda y la persona la retoma con «Consultar resultado», donde ve cada caso. Esa consulta automática nunca envía.
- Tras cualquier resultado que pudo cambiar algo, la pantalla vuelve a leer el historial, y el aviso del resultado queda arriba, a la vista. También lo hace si una escritura de ese rancho termina sin que esa pantalla la esperara (por ejemplo, la persona regresó durante «Consultar resultado» y volvió a entrar): avisa «La solicitud pendiente ya tiene resultado» y consulta de nuevo. El estado que se muestra es el del servidor en la última lectura.
- Se guarda en el almacén seguro del sistema (`PendingIntentStore`, espacio `ovimobile_pending_intents`), una entrada por cuenta y rancho cuyo nombre usa el SHA-256 de ambos. Contiene el `operation_id`, la hora del primer envío, si está en duda y el borrador: para la afiliación, la asociación (identificador y nombre), las secciones opcionales y la versión de las condiciones; para la baja, la afiliación, su versión, el motivo y el nombre de la asociación. No guarda tokens ni contraseñas. No va en la base cifrada porque esa base es la cola de capturas offline y la afiliación no es un tipo de captura offline.

### Bloqueo local (ADR-004)

Las tres pantallas se abren desde el área operativa, dentro de la puerta de protección de sesión de MOB-006: tienen el bloqueo local de 5 minutos y se tapan en la lista de aplicaciones recientes. El área de cuenta sin vínculos (una cuenta sin ranchos) no las ofrece: sin rancho activo no hay afiliación que mostrar.

Todo cambio de sesión reinicia la navegación y las cierra. Una escritura en curso termina de todos modos y su resultado actualiza la intención de la cuenta y el rancho que la enviaron; nunca se muestra en otro rancho ni a otra cuenta.

### Límites de esta entrega

- **El servidor todavía no está en `testing`.** API-013 (OviAPI) está en revisión y las pruebas usan un servicio simulado y respuestas HTTP simuladas contra el contrato. No hay prueba contra un OviAPI real. Como en el alta de ranchos, hoy nadie llega a tener sesión en la aplicación instalada (el inicio de sesión real no está integrado) y el cliente HTTP va sin token: el flujo solo se recorre en las pruebas.
- **`GET associations/` no existe en OviAPI.** El contrato la define («directorio institucional mínimo») y la aplicación la usa para elegir la asociación y para mostrar su nombre. Sin ella no se puede enviar una solicitud (no hay otra forma de identificar a la asociación sin escribir un identificador) y las afiliaciones se muestran como «Asociación (nombre no disponible)». El contrato tampoco enumera los campos de sus elementos: se leen `id` y `nombre`.
- **Las condiciones de afiliación no tienen texto ni fuente.** Ni el contrato ni el servidor publican su texto ni la versión vigente. La versión llega por configuración de compilación (`OVIAPP_AFFILIATION_TERMS_VERSION`) y la pantalla muestra, tomadas de las reglas de negocio, qué se comparte y qué cambia; dice expresamente que el texto formal todavía no está incluido. Si la versión configurada no es la vigente, el servidor responde 400 y la aplicación lo muestra.
- **Los nombres de las concesiones no están en DOC-002.** `affiliation.request` y `affiliation.request_withdrawal` son los del catálogo de API-009 que exige API-013; `CONTRATOS_API.md` 1.6.1 no los lista y su tabla dice «Dueño» y «Cualquier dueño».
- **El servidor exige además ser dueño; la aplicación no lo replica.** API-013 pide, junto con la concesión, un vínculo de perfil dueño para solicitar, pedir la baja y leer el historial. La aplicación habilita por concesión (ADR-004), envía y muestra el 403 del servidor; por eso los textos no prometen que la concesión baste a quien no es dueño.
- **Lectura del acuse de la baja tomada de API-013.** DOC-002 solo define la entrega de la baja con 202 (`UNDER_REVIEW`). Que su acuse pase a `CONFIRMED` y la repetición responda 200 cuando la salida ya surtió efecto es el comportamiento de API-013 (apoyado en ADR-005: el acuse actualizado se devuelve con su estado HTTP); de ahí sale «La baja ya surtió efecto». En cualquier caso la pantalla vuelve a leer el historial.
- **`meta.receipt` en una respuesta de éxito.** Si viene, debe ser el acuse bien formado de la operación enviada; si es de otra operación o no corresponde al estado HTTP, el resultado se trata como desconocido. Si no viene, se acepta la respuesta por su estado HTTP y su contenido, como en el alta de ranchos, aunque ADR-005 dice que toda entrega con resultado durable lo incluye.
- **Las concesiones son las de la sesión.** La aplicación todavía no carga los vínculos desde `auth/me/`; un rancho recién creado en la aplicación entra a la sesión con permisos vacíos y, hasta recargarlos del servidor, no ofrece solicitar afiliación.
- **Los campos de una afiliación y los códigos de `SECTION` son los de API-013.** El contrato no los enumera (`withdrawal_due_at` no está en el modelo de datos). Si cambian, cambia `AffiliationRecord.tryParse` y `SharedSection`.
- **No se puede cambiar lo compartido de una afiliación activa.** El contrato no tiene una ruta para eso: las secciones opcionales se eligen al solicitar y se retiran al pedir la baja.
- **El motivo del rechazo no se muestra.** Lo guarda la solicitud institucional (`resolution_reason`), que solo se lee por las rutas de la asociación; `GET R/affiliations/` no lo entrega. Tampoco distingue un rechazo de una cancelación por el sistema.
- **No se puede cancelar una solicitud pendiente ni una baja pedida.** El contrato no tiene rutas para eso.
- **Una baja vencida puede verse distinta en otras pantallas del producto** mientras el servidor no corra su tarea de vencimiento: esta pantalla usa `GET R/affiliations/`, que ya la entrega como terminada.
- **Sin notificaciones.** La aplicación no avisa cuando la asociación resuelve o cuando vence el plazo: el estado se ve al abrir la pantalla.
- **Sin reintentos automáticos con espera** ni lectura de `Retry-After`: fuera de la consulta automática al volver, todo reintento lo inicia la persona. Un 401 conserva la solicitud, pero la renovación de acceso depende del inicio de sesión real.
- **Una escritura en duda sin acuse cuyo reenvío recibe siempre un error se queda en duda** (por ejemplo, un 503 permanente porque el servidor no tiene condiciones publicadas, o un 403). No se retira porque un 404 del acuse no prueba que el primer envío no siga en curso; mientras tanto no se puede iniciar otra en ese rancho.
- **Un rechazo o un conflicto solo se ve en el momento.** Si llega con la pantalla cerrada (por un cambio de sesión o porque la persona regresó durante «Consultar resultado»), la intención se retira y no queda registro local de ese resultado. Si la persona volvió a abrir la afiliación antes de que llegara, la pantalla avisa que la solicitud pendiente ya tiene resultado y vuelve a leer el historial, pero no dice cuál fue el rechazo; el historial del servidor dice lo que quedó.
- **La corrección de una solicitud rechazada no envía `supersedes_operation_id`.** Es opcional en el contrato y API-013 no lo admite.
- **La consulta del acuse depende de `GET sync/operations/{operation_id}/`**, que OviAPI todavía no expone (ni en `testing` ni en la rama de API-013). El servidor normaliza los 404 bajo `/api/`, así que contra el de hoy la consulta respondería `404 NOT_FOUND`, indistinguible de «sin acuse»: la aplicación reenviaría la misma operación, con el mismo identificador y contenido, y que no se duplique dependería solo de la idempotencia de API-013. Hasta que exista esa ruta, la consulta nunca encuentra un acuse.
- **El almacén seguro de intenciones no se ha ejercitado en un teléfono** (igual que en el alta de ranchos): las pruebas modelan el reinicio con otra instancia sobre el mismo almacén en memoria.
- **Fechas en hora del centro de México.** No se usa la zona del rancho ni la del teléfono; si México volviera a cambiar de horario, el desfase fijo dejaría de ser correcto.
- Sin recorrido en emulador ni en teléfono.

## Almacenamiento local

Implementa la parte de dispositivo de RF-14, RNF-02 y RNF-07 (reglas de negocio 4.2–4.4, ADR-005 y ADR-007). Código en `lib/storage/`.

### Una base cifrada por cuenta

- Cada cuenta tiene **su propio archivo** SQLite cifrado con [SQLCipher](https://www.zetetic.net/sqlcipher/) (`sqflite_sqlcipher`), en la carpeta privada de bases de datos de la app. El nombre del archivo se deriva del SHA-256 del identificador de cuenta; el identificador no aparece tal cual.
- Cada cuenta tiene **su propia clave** aleatoria de 256 bits (`Random.secure()`), guardada en el almacén seguro del sistema (`flutter_secure_storage`, que la protege con el Android Keystore). La clave nunca se guarda en SQLite, en archivos o preferencias sin cifrar, en registros ni en mensajes.
- Al abrir, la base comprueba en su tabla `meta` a qué cuenta pertenece. Si no coincide, **no se abre** (tampoco se borra ni se mezcla).
- Al cerrar sesión o cambiar de cuenta, `LocalStoreController` deja de exponer de inmediato la base anterior, la cierra y suelta su referencia; después abre la de la cuenta nueva. Los datos de la cuenta anterior quedan cifrados en su archivo y reaparecen intactos cuando esa cuenta vuelve. Cambiar de rancho dentro de la misma cuenta no reabre nada.
- Si la cuenta cambia mientras una apertura sigue en curso, esa apertura se cierra al terminar y nunca se expone.

### Tablas (esquema 1)

| Tabla | Para qué sirve |
|---|---|
| `meta` | Cuenta dueña del archivo y fecha de creación. No cambia entre versiones. |
| `operations` | Cola de capturas confirmadas en el teléfono (ADR-005): `operation_id`, rancho, dispositivo, tipo, recurso, `base_version`, fecha efectiva, autorización, contexto de captura, contenido y estado (`ON_DEVICE`, `SENDING`, `CONFIRMED`, `EVIDENCE_PENDING`, `UNDER_REVIEW`, `CONFLICT`, `REJECTED`). |
| `receipts` | Acuses del servidor, uno por operación. Se guardan en la misma transacción que el cambio de estado. |
| `drafts` | Borradores que la persona aún no confirma. No son cola: eliminarlos es una acción explícita. |
| `download_packages` / `download_records` | Copias de consulta (ADR-007): un paquete en preparación (`STAGING`) y, a lo sumo, uno activo (`ACTIVE`) por rancho. |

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

La compatibilidad con pantallas pequeñas y texto grande (RNF-01 y RNF-09) se comprueba de forma repetible con **pruebas de widgets**, además del ensayo en emulador descrito arriba. `test/widgets/layout_accessibility_test.dart` fija una superficie de 360 × 640 px lógicos y, para escalas de texto 1.0, 1.3 y 2.0, sin sesión y con sesión de nombres largos, en ambos destinos:

- verifica que no haya excepciones de diseño, como desbordes de `RenderFlex`;
- verifica que la navegación, «Reintentar» y la selección de rancho sigan alcanzables y se puedan tocar, desplazando el contenido cuando haga falta;
- aplica las guías de `flutter_test`: `androidTapTargetGuideline` (48 × 48), `labeledTapTargetGuideline` y `textContrastGuideline` (4.5:1).

Para repetir solo esas pruebas:

```powershell
flutter test test/widgets/layout_accessibility_test.dart
```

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
lib/affiliations/               Afiliación del rancho: modelos, puerto
                                AffiliationService, conexión con OviAPI,
                                pantalla de estado e historial, formularios de
                                solicitud y de baja, y escrituras sin resultado
                                conocido por cuenta y rancho
lib/pages/                      Inicio y Cuenta y rancho
lib/ui/status_views.dart        Avisos de carga, error, vacío y encabezados
lib/ui/local_store_notice.dart  Aviso de fallo del almacenamiento local
test/support/fixtures.dart      Datos sintéticos y utilidades de prueba
test/support/storage_fakes.dart Dobles del almacenamiento (SQLite sin cifrar)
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
test/affiliations/              Pruebas de los modelos de afiliación, de la
                                conexión con OviAPI (respuestas simuladas) y
                                de las escrituras en duda: acuse antes de
                                reenviar y conservación entre reinicios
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
