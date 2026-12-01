# OviMobile

Aplicación móvil de OviApp para productores, trabajadores y veterinarios autorizados. Base generada con **Flutter 3.50.0 y Dart 3.14.0**, con proyectos nativos de Android e iOS.

## Qué incluye

- Inicio de sesión y registro con el logo de OviApp, validación de campos y control para mostrar u ocultar la contraseña.
- Navegación del área operativa con dos secciones: **Inicio** y **Cuenta y rancho**. Se muestra cuando hay una sesión activa.
- Barra de contexto siempre visible con la cuenta y el rancho activo. Sin sesión muestra «Sin sesión iniciada» y «Sin rancho activo». Los nombres largos se recortan a dos líneas y el lector de pantalla recibe el texto completo.
- Contexto de cuenta y rancho (`SessionController`): solo se puede activar un rancho de los vínculos activos de la cuenta y los permisos efectivos son siempre los del vínculo activo; al cambiar de rancho no se arrastran los anteriores (reglas de negocio 2.1 y ADR-004).
- Cliente de OviAPI con lector común del contrato (ADR-001 y ADR-002). Distingue éxito, error normalizado, error de transporte (sin red o tiempo agotado) y respuesta fuera de contrato (HTML, JSON no reconocido, cuerpo ausente, o encabezado `X-Request-ID` ausente o distinto de `meta.request_id`). Conserva `request_id`, tolera campos nuevos y nunca decide por el texto de `message`.
- En Inicio, estado de conexión con el servidor mediante `GET /api/v1/health/`: comprobando, disponible, sin configurar o con fallo, con botón «Reintentar». La comprobación se hace una vez al abrir y luego solo a petición; no reintenta por su cuenta.
- Mensajes en español de México que dicen qué ocurrió y qué hacer, sin códigos técnicos. Si hay `request_id`, aparece solo como «Referencia para soporte», en texto secundario.
- Interfaz fija en español de México (`es-MX`), incluidas las etiquetas propias de Material que leen los lectores de pantalla.
- Tema Material 3 con el verde de marca `0xFF395C4B`, botones de al menos 48 px lógicos y avisos con texto e icono, no solo color.
- Android 10 como mínimo (API 29), conforme al SRS, y permiso de internet.
- Almacenamiento local cifrado, una base por cuenta, con cola de capturas, acuses, borradores y copias de consulta separados por rancho (ver «Almacenamiento local»). Es la base técnica: todavía ninguna pantalla guarda ni muestra esos datos.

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
- Captura de animales, partos, pesos y demás eventos.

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
                                mensajes al usuario y estado de conexión
lib/session/                    Cuenta, ranchos, vínculos y SessionController
lib/storage/                    Almacenamiento local: apertura cifrada por
                                cuenta, esquema y migraciones, cola y acuses,
                                borradores, descargas y LocalStoreController
lib/navigation/                 AppShell, barra de contexto y lista de destinos
lib/pages/                      Inicio y Cuenta y rancho
lib/ui/status_views.dart        Avisos de carga, error, vacío y encabezados
lib/ui/local_store_notice.dart  Aviso de fallo del almacenamiento local
test/support/fixtures.dart      Datos sintéticos y utilidades de prueba
test/support/storage_fakes.dart Dobles del almacenamiento (SQLite sin cifrar)
test/config/                    Pruebas de configuración
test/api/                       Pruebas del cliente y del lector del contrato
test/session/                   Pruebas del contexto de cuenta y rancho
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
