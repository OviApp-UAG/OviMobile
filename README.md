# OviMobile

Aplicación móvil de OviApp para productores, trabajadores y veterinarios autorizados. Base generada con **Flutter 3.50.0 y Dart 3.14.0**, con proyectos nativos de Android e iOS.

## Qué incluye

- Inicio de sesión y registro con el logo de OviApp, validación de campos y control para mostrar u ocultar la contraseña.
- Navegación del área operativa con tres secciones: **Inicio**, **Animales** y **Cuenta y rancho**. Se muestra cuando hay una sesión activa. Los destinos se declaran en una lista (`lib/navigation/destinations.dart`).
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
- Consulta y alta de animales comprados, donados o por regularización (RF-05, RF-15; MOB-010): inventario en línea del rancho activo, búsqueda por folio exacto, ficha con folio, identidad de campo, edad con su precisión y calidad del registro, y alta con faltantes declarados. Ver «Animales (MOB-010)»: OviAPI todavía no expone esas rutas.

Las entradas `lib/main.dart` y `lib/main_dev.dart` abren la pantalla de acceso, que incluye **Registrarme**. Los formularios validan los datos y muestran el aviso de indisponibilidad al intentar continuar mientras se integra OviAPI. El registro con cuentas reales requiere el aviso de privacidad versionado y la verificación del correo y teléfono.

## Qué sigue sin implementarse

- Integración de inicio de sesión, renovación y cierre de sesión con OviAPI. El cliente tiene un punto de extensión para el encabezado `Authorization` (`AccessTokenProvider`).
- Consulta de `auth/me/` y `ranches/` para llenar el contexto de cuenta y rancho con datos reales.
- Sincronización: envío de la cola, consulta de acuses, reintentos y el estado «Enviando» (ADR-005). Hoy la cola guarda y conserva, pero nada la envía.
- Descarga real de paquetes de consulta (ADR-007): existe dónde guardarlos y cómo activarlos, pero no se descargan.
- Autorización offline de 7 días, contraste de reloj y bloqueo por vencimiento (4.3).
- Bloqueo local con PIN o biometría y recuperación de borradores en pantalla.
- Captura de partos, pesos y demás eventos. Del alta y la consulta de animales (MOB-010) siguen sin implementarse: el alta sin conexión por la cola local, la consulta de la copia offline, la fotografía de la ficha, el alta por un perfil distinto del dueño, los progenitores externos o presuntos, los identificadores físicos, la genealogía, el historial y completar faltantes (ver «Límites de esta entrega» de MOB-010).

## Ranchos

«Cuenta y rancho» lista los vínculos activos de la cuenta, cada uno con su perfil, y permite elegir el rancho activo. Los permisos efectivos son siempre los del vínculo activo; al cambiar de rancho no se arrastra ninguno del anterior (reglas de negocio 2.1).

Elegir otro rancho y agregar el rancho recién creado cambian la sesión. Por la regla de protección de sesión de MOB-006, todo cambio de sesión bloquea la aplicación y reinicia la navegación: aparece «Sesión bloqueada», la persona toca «Desbloquear» y vuelve al inicio. La confirmación («Ahora trabajas en …» o «Rancho creado. Ahora trabajas en …») no se pierde con ese reinicio: se registra antes del cambio en un aviso de un solo uso (`RanchChangeNotices`, `lib/ranches/ranch_change_notices.dart`), que vive fuera del navegador, y se muestra en el inicio al desbloquear, como región viva para lectores de pantalla y con el botón «Entendido».

- El aviso es de la cuenta y del rancho que confirma: si antes de mostrarse cambia la cuenta o el rancho activo, se descarta y no aparece a nadie (tampoco si la primera cuenta vuelve).
- Se entrega una sola vez: desaparece al tocar «Entendido» o al ir a otro destino, y no reaparece en otra reconstrucción ni tras un bloqueo posterior sin cambio de sesión.
- Si tras el cambio la aplicación queda en «Acceso offline no disponible» (página de MOB-006), el aviso no se muestra ahí; queda pendiente hasta que la sesión vuelva a admitir contenido, siempre que la cuenta y el rancho sigan siendo los mismos.

Con sesión y con un servicio de ranchos disponible aparece «Crear rancho» (`lib/ranches/create_ranch_page.dart`):

- Pide lo que exige `POST ranches/`: nombre (2 a 120 caracteres), país (México preseleccionado, u otro por su código de dos letras), estado, municipio, localidad, ubicación descriptiva y zona horaria (lista de zonas de México, u otra por su identificador IANA). UPP, dirección y coordenadas son opcionales; la app no genera ni verifica una UPP, y latitud y longitud se dan juntas o ninguna.
- No pide ni ofrece afiliación: el rancho es independiente y quien lo crea queda como dueño responsable.
- Es una acción en línea con `operation_id` (ADR-005). Al empezar el envío se congela el contenido: el alta queda registrada, con su identificador, sus datos y la hora del primer envío, en `PendingRanchCreations` (`lib/ranches/pending_ranch_creations.dart`), fuera del formulario y por cuenta.
- Si no se sabe el resultado (sin conexión, tiempo agotado, 5xx o respuesta fuera de contrato), el formulario muestra los datos enviados en solo lectura, avisa que no se sabe si el rancho se creó y ofrece una sola acción: «Reintentar el envío», con el mismo identificador y el mismo contenido. No se pueden cambiar los datos ni empezar otra alta en esa cuenta hasta conocer el resultado.
- Ese alta en duda sobrevive a salir del formulario: el diálogo de salida lo dice, al volver a «Crear rancho» aparece el mismo contenido congelado y «Cuenta y rancho» muestra un aviso persistente (icono y texto) con el botón «Reintentar el alta». El alta de una cuenta nunca se muestra a otra; al cerrar sesión se conserva en memoria y reaparece solo si vuelve la misma cuenta.
- `401` (acceso vencido) y `429` (demasiadas solicitudes) dicen que el servidor no procesó la solicitud: el alta se conserva igual, congelada y con el mismo identificador, para reintentar el mismo envío más tarde o tras recuperar el acceso. Si nunca hubo un resultado desconocido, el formulario y «Cuenta y rancho» dicen que el servidor no procesó el alta, no que no se sabe si se creó.
- Quien decide si el alta se retira es `PendingRanchCreations`, con la respuesta (`RanchCreationFailed.kind`: `outcomeUnknown`, `retryLater` o `knownRejection`) y con el historial del alta (`PendingRanchCreation.inDoubt`, que se marca con el primer resultado desconocido y no se borra hasta que el alta termina):

  | Respuesta | Primer envío (nunca estuvo en duda) | Reintento de un alta que ya estuvo en duda |
  |---|---|---|
  | 201 | termina | termina |
  | `400 VALIDATION_ERROR`, `409 IDEMPOTENCY_CONFLICT` | termina | termina |
  | 401, 429 | se conserva | se conserva |
  | Otro 4xx (403, 404, 409 de estado o versión, 413, 415…) | termina como rechazo conocido | se conserva en duda |
  | 5xx, sin conexión, tiempo agotado, fuera de contrato | se conserva y queda en duda | se conserva |

- Un 4xx que no es de validación ni de idempotencia solo es rechazo conocido si el alta nunca estuvo en duda: entonces el formulario dice que el rancho no se creó y deja corregir los datos. Sobre un alta en duda (por ejemplo, tiempo agotado y luego 403 al reintentar), esa respuesta habla del reintento y no de lo que pasó con el primer envío: el formulario sigue congelado, muestra el mensaje del catálogo y aclara que sigue sin saberse si el rancho se creó. Después de un rechazo conocido o de validación los datos se pueden corregir y el envío siguiente es otra operación, con identificador nuevo.
- `409 IDEMPOTENCY_CONFLICT` no significa que el rancho no se creó: el primer envío con ese identificador conserva su resultado. Se muestra el mensaje del catálogo, que pide revisar lo registrado antes de intentar de nuevo, y el alta en duda se retira porque reintentar con ese identificador daría siempre el mismo 409.
- Si la sesión cambia de cuenta con el formulario abierto, el formulario se cierra sin enviar. Si cambia mientras un alta está en curso, su resultado actualiza solo el alta en duda de la cuenta que la envió: el rancho no se agrega a la otra cuenta ni se le muestran avisos.
- Los rechazos del servidor (`400 VALIDATION_ERROR`) se muestran junto a cada campo, también los del país y la zona horaria elegidos de la lista, y se conserva lo capturado.
- Los límites de longitud se cuentan en caracteres Unicode, no en unidades UTF-16. La zona horaria acepta identificadores IANA con la forma `Area/Ubicacion` y `UTC`.
- Una respuesta 201 cuyo Rancho no cumple el contrato (identificador que no es UUID, versión fuera de 1 a 2147483647, `created_at`/`updated_at` sin forma de instante con zona, país que no es de dos letras o UPP vacía) se trata como resultado desconocido, no como éxito.
- Si el servidor advierte una coincidencia con otro rancho, la advertencia viaja en el mismo aviso de un solo uso que la confirmación del alta y se ve al desbloquear; no contiene ningún dato del otro rancho y los ranchos nunca se fusionan.

### Límites de esta entrega

- **No está integrada con un servidor.** OviAPI aún no implementa `ranches/` (API-011) ni el inicio de sesión real (API-006); el registro y la verificación de contactos (API-005) están en revisión y la app tampoco los usa todavía (MOB-004). `ApiRanchService` se probó contra el contrato con respuestas simuladas, no contra OviAPI. Como la aplicación arranca en la pantalla de acceso y el inicio de sesión todavía no está integrado, hoy «Crear rancho» no es alcanzable en la aplicación: solo lo recorren las pruebas de widgets.
- **Huecos del contrato** (`CONTRATOS_API.md`) que impiden completar la integración y que no se resolvieron inventando campos:
  - No define cómo viaja la advertencia de coincidencia en la respuesta de `POST ranches/`. `ApiRanchService` siempre entrega «sin coincidencia»; el aviso solo se comprueba en las pruebas de widgets.
  - `POST ranches/` devuelve el rancho, pero no el vínculo ni las concesiones de quien lo creó. La app agrega el vínculo como dueño con permisos vacíos hasta que exista una consulta que los entregue.
  - El catálogo de países no existe; por eso solo se ofrece México u otro código escrito a mano.
- **No implementado en esta entrega** (el contrato sí lo permite):
  - Cargar el vínculo propio con cada rancho. `GET R/members/` permite a cada persona leer su propio vínculo «por `me`» (`CONTRATOS_API.md`, tabla de miembros), pero la app no lo usa; además, el contrato no detalla la forma exacta de ese filtro. Por eso todavía no se carga «mis ranchos con mi perfil en cada uno» desde el servidor.
  - Consultar el resultado de un alta en duda. Las escrituras en línea usan el mismo registro central de `operation_id` que la sincronización y `GET sync/operations/{operation_id}/` consulta el acuse del propio autor (`CONTRATOS_API.md`, ADR-005), así que es posible por contrato; aquí no se implementa y la app solo reintenta con el mismo identificador y el mismo contenido.
- **Un alta en duda que recibe siempre 403 o 404 no tiene salida en esta versión.** Si el primer envío tuvo un resultado desconocido y los reintentos reciben de forma permanente 403 o 404 (por ejemplo, porque se retiró un permiso), el alta se conserva en duda y la persona no puede capturar otra en esa cuenta mientras la aplicación siga abierta: retirarla permitiría un segundo envío con otro identificador y, si el primero sí creó el rancho, dos ranchos. La salida correcta es consultar el acuse con `GET sync/operations/{operation_id}/`, que no está implementado (ver arriba). Como el alta vive en memoria, cerrar por completo la aplicación la descarta; en ese caso hay que revisar la lista de ranchos antes de capturar de nuevo.
- **El alta en duda vive solo en memoria.** Sobrevive a salir del formulario y a cerrar sesión, pero si el proceso de la aplicación muere, el pendiente en memoria se pierde. Guardarlo de forma durable necesita una tabla a nivel de cuenta en la base cifrada y coordinar la versión del esquema con MOB-006; no se agrega ninguna migración en esta entrega. Si eso ocurre, la persona debe revisar su lista de ranchos antes de capturar de nuevo, porque un envío nuevo lleva otro identificador.
- **Un rancho recién creado no tiene autorización offline.** El vínculo se agrega como dueño con permisos vacíos y la autorización offline solo la entregará API-028 (`POST sync/authorization/` con el rancho nuevo), que no existe. Mientras tanto, con la puerta de MOB-006, crear un rancho deja la aplicación en «Acceso offline no disponible»: el rancho queda en la sesión y activo, pero no se muestra contenido ni la confirmación. Las pruebas que recorren el flujo completo usan una dependencia de prueba que simula al servidor autorizando al dueño (`ownerAuthorizedSessionNavigation`, en `test/support/ranch_fakes.dart`), y una prueba aparte comprueba el caso sin autorización.
- **En producción no se llega a estas pantallas.** `lib/main.dart` no pasa dependencias de protección de sesión (`sessionNavigation` es `null` hasta que existan API-028 y los adaptadores nativos de reloj y desbloqueo), así que la puerta de MOB-006 bloquea toda sesión. Por la misma razón, una cuenta sin ningún vínculo autorizado no puede llegar a «Crear rancho» para dar de alta su primer rancho; la página lo permite por sí sola y así se prueba, pero en la aplicación completa depende de lo que defina API-028.
- `ApiRanchService.listRanches` lee `GET ranches/` con la paginación de ADR-003, pero ninguna pantalla lo usa todavía.
- No se guardan borradores del formulario antes de enviarlo: solo el contenido de un alta ya enviada y sin resultado conocido.

## Animales (MOB-010)

Destino «Animales» (`lib/features/animals/`). Implementa la parte móvil en línea de RF-05 y RF-15 contra `CONTRATOS_API.md` 1.6.5 y 1.6.3:

| Ruta | Uso |
|---|---|
| `GET /api/v1/ranches/{ranch_id}/animals/?page=&page_size=&ordering=folio[&folio=]` | Lista paginada (ADR-003) ordenada por folio; filtro de folio exacto; búsqueda de un progenitor del rancho |
| `GET /api/v1/ranches/{ranch_id}/animals/{animal_id}/` | Ficha |
| `POST /api/v1/ranches/{ranch_id}/animals/` | Alta: `AnimalCompra` + `motivo_ingreso` + `operation_id` (ADR-005) |
| `GET /api/v1/catalogs/?kind=BREED` y `?kind=COLOR` | Razas y colores |

**Lista.** Explica cada estado sin tratarlo como error: sin sesión, sin rancho activo, vínculo sin `animals.view`, servidor sin configurar, cargando, error con «Reintentar» y referencia de soporte, vacío y lista. Cada renglón muestra el folio destacado, sexo, raza y la calidad del registro con icono y texto. Muestra el total filtrado del servidor; «Cargar más» pide la página siguiente solo a petición, y una respuesta de una consulta anterior (por ejemplo, la que llega tarde tras cambiar el filtro de folio) se descarta y no pisa lo visible. Un doble toque en «Registrar animal», «Reintentar» o una ficha abre una sola página. La búsqueda es por folio exacto, sin distinguir mayúsculas ni espacios de borde.

**Ficha.** Folio al frente; sexo, raza, color e ingreso; edad con su precisión: con nacimiento exacto, la fecha y la edad calculada; con estimación, «Edad aproximada», su fecha de estimación y la edad aproximada a hoy, nunca una fecha de nacimiento derivada; sin dato, «Nacimiento sin registrar». Los campos que el servidor omite por permiso (`etapa`, `fecha_nacimiento`, `edad_estimada`, `corral_id`; 1.6.1: «se omiten», no se vuelven `null`) se distinguen de `null`: la ficha dice que no están disponibles con los permisos del perfil y no afirma «sin registrar» ni «sin calcular»; un animal sin ellos no invalida la página. Calidad del registro, alerta «Pendiente de evidencia» (A-12: estado `EVIDENCE_PENDING`, faltante pendiente de `evidence_ids` o `evidence_ids` vacío, el mismo criterio en ficha y lista, también en una ficha provisional) y faltantes pendientes con campo, motivo y fecha de registro. Padres cuando el servidor los incluye: «Desconocido» se muestra como tal, distinto de un externo (A-28). Estado de inventario, etapa (marcada «estimada» si no hay nacimiento exacto) y gestación; un código que esta versión no reconoce se muestra como «no reconocido», nunca como un estado conocido. Ninguna pantalla muestra identificadores internos (UUID); solo la referencia de soporte en los avisos de error.

**Catálogos.** La app no tiene ninguna lista fija de códigos de raza o color: el contrato publica las etiquetas iniciales (reglas 5.1), no los códigos. Para capturar solo se ofrecen las entradas activas y vigentes ese día (`valid_from` ≤ hoy y, si existe, `valid_until` ≥ hoy); para mostrar, la etiqueta del catálogo (también la de una entrada inactiva) o «Código no reconocido: …». `AnimalCatalog.toOptionMap()` entrega el mapa código → etiqueta que espera la captura de partos (MOB-015). El sexo es el enum fijo del contrato con las etiquetas de 5.1.

**Alta** («Registrar animal»):

- Solo se ofrece al **dueño** del rancho activo con `animals.create` (ver límites). La persona confirma explícitamente que es la propietaria; sin esa confirmación no se envía. Con `animals.create` y otro perfil, la pantalla lo explica y no ofrece el alta.
- Obligatorios, sin nada preseleccionado: folio, sexo, raza, color, motivo de ingreso (compra, donación o regularización), fecha de ingreso, qué se sabe del nacimiento, del peso, de la madre y del padre, y la confirmación del propietario.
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

**Altas en duda** (`PendingAnimalRegistrations`, fuera del `MaterialApp`, por cuenta y rancho): el alta se registra antes de enviarse con su `operation_id`, su borrador congelado y la hora del primer envío. Mientras se conserva, el formulario queda en solo lectura con una única acción, «Reintentar el envío», que manda el mismo identificador y el mismo contenido; «Animales» muestra un aviso por cada alta conservada del rancho activo, con «Reintentar». Los textos dicen lo que se sabe: «No sabemos si el animal se registró» si estuvo en duda (con el mensaje del catálogo de la última respuesta y la aclaración de que sigue sin saberse), o que el envío no se procesó (401/429 en un alta que nunca estuvo en duda); nunca «El animal no se registró» sobre un alta en duda. Se retira solo con un resultado que la termina, según la tabla de `PendingAnimalRegistrations.settles` (201/202, 400, 409 de folio o de idempotencia; otro 4xx solo si nunca estuvo en duda). Si el servicio falla con un `Error` de programación, el alta no se queda «Enviando»: queda en duda y el error se informa. Mientras haya un alta en duda o en curso con un folio (normalizado) en un rancho, esa cuenta no puede empezar otra con ese folio en ese rancho; con otro folio, o con el mismo folio en otro rancho, sí. Nunca se muestra ni se reintenta desde otra cuenta u otro rancho, y sobrevive al bloqueo y reinicio del navegador y al cierre de sesión.

### Límites de esta entrega

- **No está integrada con un servidor.** OviAPI no implementa todavía API-015 ni API-016. `ApiAnimalService` se probó contra el contrato con respuestas simuladas, no contra OviAPI: no hay integración probada, y una interfaz con datos simulados no sustituye la integración aceptada. Como la aplicación arranca en la pantalla de acceso y el inicio de sesión todavía no está integrado, hoy «Animales» no es alcanzable en la aplicación: solo lo recorren las pruebas de widgets. Además, en producción la puerta de protección de sesión de MOB-006 bloquea toda sesión mientras no existan API-028 y los adaptadores nativos (ver «Ranchos»).
- **Alta solo en línea.** El alta sin conexión por la cola local (`ANIMAL_CREATE` en `sync/operations/`, reglas 4.1) no se implementa: la lista de tipos de la cola es de otro módulo y nada envía la cola todavía (MOB-020).
- **Consulta solo en línea.** No se lee la copia offline descargada (MOB-019).
- **Fotografía.** La app aún no puede subir archivos (faltan API-020 y el envío de MOB-014), así que el alta se envía sin `evidence_ids` y la calidad final la calcula el servidor. La fotografía se adjuntará a la misma ficha cuando la aplicación pueda enviar fotos; esta versión no lo hace ni lo promete como función disponible. No se simula la selección de una foto.
- **Propietario: hueco del contrato que debe decidir el equipo.** `propietario_id` debe ser un dueño o custodio válido del rancho, pero `GET R/members/` solo lo puede listar el dueño. Por eso el alta solo se ofrece al dueño, que se confirma a sí mismo como propietario; un trabajador con `animals.create` no puede registrar desde esta versión.
- **Progenitores externos o presuntos** (`EXTERNAL`/`PRESUMED`) no se ofrecen: dependen de las referencias externas de genealogía (MOB-012/API-018). Tampoco la certeza «verificada genéticamente», que requiere evidencia.
- **Zona horaria.** «Hoy», para rechazar fechas futuras, es la fecha del dispositivo; la zona del rancho la aplica el servidor.
- **Identificadores físicos.** `GET A/identifiers/` no se muestra: el contrato no define la forma de cada identificador en la respuesta.
- **No incluido:** genealogía de tres generaciones (MOB-012), historial, corrección de folio, completar faltantes (`A/completions/`), filtros distintos del folio, consultar el acuse de un alta en duda (`GET sync/operations/{operation_id}/`) y abrir la ficha de un progenitor desde la ficha.
- **Un alta en duda rechazada de forma permanente no tiene salida.** Si un alta en duda recibe 403 o 404 en cada reintento (por ejemplo, se retiró el permiso o el rancho dejó de ser consultable), se conserva en duda con su aviso y «Reintentar» seguirá recibiendo el mismo rechazo. La salida correcta es consultar el acuse `GET sync/operations/{operation_id}/`, que esta versión no implementa; mientras tanto el aviso se pierde solo al cerrar la aplicación (ver el punto siguiente).
- **El alta en duda vive en memoria.** Si el proceso de la aplicación termina, se pierde; guardarla de forma durable requiere coordinar el esquema local de MOB-006. En ese caso hay que buscar el folio en la lista antes de capturarlo de nuevo.
- **Ambigüedades del contrato resueltas sin inventar campos:** forma de `data` en `GET catalogs/` (se lee como lista de elementos; si un elemento trae `kind`, debe coincidir); tipo de `valid_from`/`valid_until` (se acepta fecha o instante); contenido de un `202` (se exige el acuse `UNDER_REVIEW`); rutas de los faltantes (`sexo`, `fecha_nacimiento`, `peso_actual_kg`, `madre`, `padre`); `etapa` nula cuando el servidor no la puede calcular; certeza de un progenitor `UNKNOWN` (se envía `DECLARED`); y la fotografía faltante, que no se declara como faltante sino que se deja al estado «Pendiente de evidencia».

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

`test/widgets/animal_layout_accessibility_test.dart` aplica las mismas comprobaciones a «Animales»: la lista con un alta en duda, el formulario «Registrar animal» con todos sus errores y la ficha con faltantes y edad aproximada, a 360 × 640 y escalas 1.0, 1.3 y 2.0.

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
                                mensajes al usuario y estado de conexión
lib/session/                    Cuenta, ranchos, vínculos y SessionController
lib/storage/                    Almacenamiento local: apertura cifrada por
                                cuenta, esquema y migraciones, cola y acuses,
                                borradores, descargas y LocalStoreController
lib/navigation/                 AppShell, barra de contexto y lista de destinos
lib/ranches/                    Alta de ranchos: modelos y validación, puerto
                                RanchService, conexión con OviAPI, formulario,
                                altas sin resultado conocido por cuenta y
                                avisos de un solo uso del cambio de rancho
lib/features/animals/           Animales (MOB-010): validación, modelos y
                                catálogos, borrador del alta, puerto
                                AnimalService, conexión con OviAPI, altas en
                                duda, lista, ficha y alta
lib/pages/                      Inicio y Cuenta y rancho
lib/ui/status_views.dart        Avisos de carga, error, vacío y encabezados
lib/ui/local_store_notice.dart  Aviso de fallo del almacenamiento local
test/support/fixtures.dart      Datos sintéticos y utilidades de prueba
test/support/storage_fakes.dart Dobles del almacenamiento (SQLite sin cifrar)
test/support/animal_fakes.dart  Doble del servicio de animales y datos sintéticos
test/config/                    Pruebas de configuración
test/api/                       Pruebas del cliente y del lector del contrato
test/session/                   Pruebas del contexto de cuenta y rancho
test/ranches/                   Pruebas de los modelos de rancho, de la
                                conexión con OviAPI (respuestas simuladas),
                                de las altas en duda y de los avisos
test/features/animals/          Pruebas de validación, modelos, borrador,
                                conexión con OviAPI (respuestas simuladas) y
                                altas en duda de MOB-010
test/storage/                   Pruebas de migraciones, repositorios,
                                separación por cuenta, controlador y
                                resistencia a reintentos y cierres abruptos
test/widgets/                   Pruebas de navegación, conexión, 360 px,
                                accesibilidad y aviso de almacenamiento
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
