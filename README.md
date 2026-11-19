# OviMobile

Aplicación móvil de OviApp para productores, trabajadores y veterinarios autorizados. Base generada con **Flutter 3.50.0 y Dart 3.14.0**, con proyectos nativos de Android e iOS.

## Qué incluye

- Navegación inferior con dos secciones: **Inicio** y **Cuenta y rancho**. Los destinos se declaran en una lista (`lib/navigation/destinations.dart`); agregar una sección futura es agregar una entrada.
- Barra de contexto siempre visible con la cuenta y el rancho activo. Sin sesión muestra «Sin sesión iniciada» y «Sin rancho activo». Los nombres largos se recortan a dos líneas y el lector de pantalla recibe el texto completo.
- Contexto de cuenta y rancho (`SessionController`): solo se puede activar un rancho de los vínculos activos de la cuenta y los permisos efectivos son siempre los del vínculo activo; al cambiar de rancho no se arrastran los anteriores (reglas de negocio 2.1 y ADR-004).
- Cliente de OviAPI con lector común del contrato (ADR-001 y ADR-002). Distingue éxito, error normalizado, error de transporte (sin red o tiempo agotado) y respuesta fuera de contrato (HTML, JSON no reconocido, cuerpo ausente, o encabezado `X-Request-ID` ausente o distinto de `meta.request_id`). Conserva `request_id`, tolera campos nuevos y nunca decide por el texto de `message`.
- En Inicio, estado de conexión con el servidor mediante `GET /api/v1/health/`: comprobando, disponible, sin configurar o con fallo, con botón «Reintentar». La comprobación se hace una vez al abrir y luego solo a petición; no reintenta por su cuenta.
- Mensajes en español de México que dicen qué ocurrió y qué hacer, sin códigos técnicos. Si hay `request_id`, aparece solo como «Referencia para soporte», en texto secundario.
- Interfaz fija en español de México (`es-MX`), incluidas las etiquetas propias de Material que leen los lectores de pantalla.
- Tema Material 3 con el color semilla `0xFF28613D`, botones de al menos 48 px lógicos y avisos con texto e icono, no solo color.
- Android 10 como mínimo (API 29), conforme al SRS, y permiso de internet.

No hay datos ni cuentas de demostración en la entrada normal `lib/main.dart`: la aplicación siempre arranca sin sesión y no incluye el flujo de autenticación simulado. Los datos sintéticos, con nombres claramente ficticios, solo existen en `test/` y en la demostración de desarrollo de MOB-004 (`lib/main_dev.dart`).

## Qué sigue sin implementarse

- Inicio de sesión real, renovación y cierre de sesión. Los formularios de MOB-004 son una demostración: no crean cuentas ni sesiones. El cliente tiene un punto de extensión para el encabezado `Authorization` (`AccessTokenProvider`), pero hoy no recibe ningún token.
- Consulta de `auth/me/` y `ranches/` para llenar el contexto de cuenta y rancho con datos reales.
- Almacenamiento local en SQLite, cola offline y sincronización.
- Captura de animales, partos, pesos y demás eventos.

Una interfaz con datos simulados no sustituye la integración aceptada con OviAPI.

## Demostración de MOB-004

Para abrir los formularios simulados, usa el punto de entrada de desarrollo con datos ficticios:

```powershell
flutter run --target lib/main_dev.dart -d <id-del-dispositivo>
```

Los botones de la demostración aparecen en Inicio, debajo de la bienvenida. El acceso admite correo o teléfono internacional con `+` y código de país. El registro lleva a la verificación simulada de correo y teléfono con el código `123456`. La demostración no crea cuentas ni sesiones y no envía mensajes. El alta real queda pendiente de API-005 y del aviso de privacidad versionado. Usa `lib/main.dart` para cualquier compilación distribuible; `lib/main_dev.dart` se reserva para desarrollo y pruebas.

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

El análisis y las pruebas pueden ejecutarse sin teléfono ni SDK Android:

```powershell
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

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

No se ha probado en un teléfono físico ni en otras versiones de Android; el mínimo declarado sigue siendo Android 10 (API 29).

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
lib/main_dev.dart               Entrada a la demostración de MOB-004
lib/app.dart                    OviApp, tema y composición de dependencias
lib/auth/                       Formularios, interfaces de servicio y simulador
                                de desarrollo (MOB-004)
lib/config/api_config.dart      Dirección de OviAPI (--dart-define) y validación
lib/api/                        Cliente HTTP, lector del contrato, resultados,
                                mensajes al usuario y estado de conexión
lib/session/                    Cuenta, ranchos, vínculos y SessionController
lib/navigation/                 AppShell, barra de contexto y lista de destinos
lib/pages/                      Inicio y Cuenta y rancho
lib/ui/status_views.dart        Avisos de carga, error, vacío y encabezados
test/support/fixtures.dart      Datos sintéticos y utilidades de prueba
test/config/                    Pruebas de configuración
test/api/                       Pruebas del cliente y del lector del contrato
test/session/                   Pruebas del contexto de cuenta y rancho
test/widgets/                   Pruebas de navegación, conexión, 360 px y
                                accesibilidad
test/integration/               Comprobación opcional contra un OviAPI real
test/app_test.dart              Prueba de arranque
test/auth_test.dart             Pruebas de acceso y verificación simulados
android/                        Proyecto nativo, Android 10+, wrappers de Gradle
ios/                            Proyecto nativo de iOS
pubspec.yaml                    Dependencias y versión de la aplicación
pubspec.lock                    Dependencias resueltas; conservar en Git
```

Dependencias de la aplicación: `material_ui` y `http` (paquete oficial de dart.dev). No se usa un gestor de estado externo: el estado vive en `ChangeNotifier` y se comparte con `InheritedNotifier`.

Se mantiene material_ui, usado por la plantilla oficial de esta versión de Flutter. No mezcles tipos de material_ui con los del antiguo flutter/material.dart. Referencia: [migración de los componentes Material](https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui).

## Integración y colaboración

El móvil consume [OviAPI](https://github.com/OviApp-UAG/OviAPI) por HTTPS bajo `/api/v1/`, con los contratos de [OviDocs](https://github.com/OviApp-UAG/OviDocs/blob/main/arquitectura/CONTRATOS_API.md). SQLite se incorporará como almacenamiento local según las reglas de cola, permisos y acuses del [SRS de OviDocs](https://github.com/OviApp-UAG/OviDocs/blob/main/requerimientos/REQUERIMIENTOS.md). Por ahora la aplicación no guarda datos y solo consulta la disponibilidad del servidor.

Las claves, rutas locales, cachés y firmas quedan excluidas de Git. Conserva pubspec.lock, .metadata y los wrappers de Gradle. Trabaja en una rama por cambio y abre un PR hacia testing conforme al flujo del equipo.
