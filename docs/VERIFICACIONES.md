# Verificaciones de OviMobile

Qué se comprueba, cómo repetirlo en otro equipo y qué evidencia hay hasta hoy. Corresponde a MOB-003 y a RNF-01 (compatibilidad), RNF-03 (que otra persona pueda repetirlo sin ayuda del autor) y RNF-07 (integridad de la cola) del SRS.

Los comandos suponen que estás en la raíz del repositorio y que `flutter` y `dart` están en el PATH. Si no lo están, usa la ruta completa del `dart` de tu SDK de Flutter (por ejemplo `C:\src\flutter\bin\dart.bat`); las herramientas localizan Flutter a partir de él.

## Resumen

| Comprobación | Dónde corre | Qué demuestra |
|---|---|---|
| Formato, análisis y pruebas de host | Cualquier equipo y CI | El código compila, sigue el estilo y pasa las pruebas con SQLite sin cifrar y dobles del almacén de claves |
| Compilación del APK de depuración | Equipo con Android SDK y CI | El proyecto nativo y sus dependencias compilan |
| Pruebas de integración | Teléfono o emulador | SQLCipher y el almacén seguro reales: cifrado, separación por cuenta, persistencia y cambio de cuenta |
| Ensayo de cierre y reinicio | Teléfono o emulador | Matar el proceso en plena captura no pierde, duplica ni deja a medias la cola ni el borrador |

## Una sola orden

```powershell
dart run tool/verificar.dart
```

Corre, en este orden, formato (`lib`, `test`, `integration_test`, `tool`), `flutter analyze` y `flutter test`, aunque alguno falle, y termina con una tabla de resultados. Opciones:

| Opción | Efecto |
|---|---|
| `--dispositivo <serial>` | Agrega las pruebas de integración y el ensayo de cierre y reinicio en ese teléfono o emulador. El serial es el que muestra `flutter devices` |
| `--permitir-desinstalar` | Autoriza los pasos en dispositivo aunque OviApp ya esté instalada ahí; ver «Protección contra pérdida de datos» |
| `--apk` | Agrega `flutter build apk --debug`. Va al final para que el `app-debug.apk` que queda en `build/` sea el de la aplicación y no el de las pruebas |
| `--ayuda` | Muestra el uso |

Los pasos de dispositivo y de compilación se omiten si falló formato, análisis o pruebas de host.

Códigos de salida, iguales en `verificar.dart` y `ensayo_reinicio.dart`: `0` todo lo ejecutado pasó; `1` alguna comprobación falló; `2` el entorno no permitió ejecutar (no hay dispositivo, falla la compilación, falta Flutter); `64` argumentos incorrectos.

En Windows, si Gradle falla con «Unable to establish loopback connection», define antes una carpeta temporal corta y sin espacios:

```powershell
New-Item -ItemType Directory -Force C:\src\tmp | Out-Null
$env:JAVA_TOOL_OPTIONS = '-Djdk.net.unixdomain.tmpdir=C:\src\tmp'
```

## Protección contra pérdida de datos

Las pruebas de integración y el ensayo instalan un APK con el mismo identificador que la aplicación (`com.oviapp.ovimobile`), sustituyen lo que haya instalado y lo desinstalan al terminar. Con eso se borran los datos locales de esa instalación: las capturas pendientes y las claves de la base.

Por eso `tool/verificar.dart` y `tool/ensayo_reinicio.dart` comparten una misma comprobación (`tool/src/device_guard.dart`) que corre **antes** de cualquier paso que instale, sustituya o desinstale:

- Si la aplicación no está instalada en el dispositivo, continúan.
- Si está instalada y no se indicó `--permitir-desinstalar`, se detienen con código `2` sin tocar el dispositivo. En `verificar.dart` el paso «Protección del dispositivo» aparece como «detenido» y los pasos de dispositivo, como omitidos.
- Si está instalada y se indicó `--permitir-desinstalar`, muestran una advertencia y continúan. Úsalo solo en un teléfono o emulador de pruebas.
- Si no se puede saber si está instalada (adb no responde, el dispositivo no terminó de arrancar), se detienen: ante la duda no se supone que el dispositivo está limpio.

La protección solo cubre estos dos comandos. Quien ejecute `flutter test integration_test` directamente no pasa por ella; ver la advertencia de esa sección.

## Verificación automática en GitHub

`.github/workflows/verificaciones.yml` corre `dart run tool/verificar.dart --apk` en cada Pull Request hacia `testing` o `main`, y a mano desde la pestaña Actions. Usa Flutter 3.50.0 (fijado en el archivo), Java 17 y solo acciones oficiales de GitHub; no usa secretos. Deja el APK de depuración como artefacto durante 7 días.

No corre pruebas en dispositivo: en emulador de CI son lentas e inestables. Esas se ejecutan a mano y su evidencia se registra en este documento.

**Estado:** su primera corrida fue la del Pull Request #46, sobre el commit `6610ada`, y pasó en 9 min 39 s con el APK como artefacto. La segunda, sobre `f24eabe`, falló con razón: al combinarse con `testing` detectó una prueba de MOB-005 (`test/account_security_pages_test.dart`) que buscaba el botón de regreso por su etiqueta en inglés, rota desde que MOB-001 fijó el idioma en español de México; se corrigió en este mismo cambio. El repositorio es privado y cada corrida consume minutos de Actions de la organización.

## Pruebas de integración en dispositivo

```powershell
flutter test integration_test -d <serial>
```

| Archivo | Qué comprueba |
|---|---|
| `integration_test/local_store_device_test.dart` | La base se crea cifrada, se relee tras cerrar, no abre con otra clave ni se borra por intentarlo, y otra cuenta obtiene archivo y clave distintos |
| `integration_test/account_switch_persistence_test.dart` | La cuenta A encola y guarda borradores en dos ranchos; la cuenta B, en el mismo teléfono, no ve nada de A; al volver, A conserva todo con los mismos estados. Lo mismo con `SessionController` y `LocalStoreController` reales, incluido que cambiar de rancho no reabre la base |

Usan cuentas y ranchos sintéticos y borran sus archivos y claves al terminar.

> **Advertencia:** `flutter test integration_test` instala un APK de pruebas con el mismo identificador que la aplicación (`com.oviapp.ovimobile`) y lo **desinstala al terminar**, junto con sus datos locales. Esta orden **no tiene protección propia**: no la corras directamente en un teléfono que tenga capturas sin sincronizar. Usa `dart run tool/verificar.dart --dispositivo <serial>`, que comprueba antes si la aplicación ya está instalada.

## Ensayo de cierre y reinicio durante una captura

```powershell
dart run tool/ensayo_reinicio.dart --dispositivo <serial>
```

Todavía no hay formularios de captura, así que la captura se ejercita en la capa real de almacenamiento. El script compila e instala una herramienta de pruebas (`tool/restart_rehearsal/main.dart`, que en pantalla dice que no es la aplicación) y repite este ciclo:

1. La herramienta abre la base cifrada de una cuenta sintética, informa por logcat todo lo que encuentra y sigue capturando: guarda un borrador y encola una operación, una tras otra, cada 15 ms. Acusa cada escritura solo después de que quedó guardada.
2. Tras al menos 15 operaciones acusadas, y con un retraso aleatorio, el script mata el proceso con `adb shell am force-stop`.
3. Al relanzarla, el script compara lo que la herramienta encuentra con lo que había acusado.

Comprobaciones en cada arranque:

1. Toda operación acusada antes del cierre sigue en la cola.
2. La cola es exactamente la secuencia 1..m: sin huecos, sin repetidas y con el mismo conteo que informa `pendingCount`.
3. Cada operación se lee completa y cuadra con su suma de verificación.
4. El borrador existe y no retrocedió respecto del último guardado acusado.
5. La base abre con la misma clave del almacén seguro.
6. Ninguna operación es rechazada como duplicada al continuar.

Opciones:

| Opción | Efecto |
|---|---|
| `--ciclos N` | Número de cierres forzados; 3 por omisión |
| `--modo debug\|release` | Modo de compilación de la herramienta; `release` ejercita SQLCipher y el almacén seguro con R8 |
| `--reinicio-dispositivo` | Agrega un ciclo que reinicia el teléfono (`adb reboot`) en vez de cerrar la app, para comprobar que la clave sobrevive al reinicio |
| `--permitir-desinstalar` | Permite continuar si `com.oviapp.ovimobile` ya está instalado |
| `--evidencia <carpeta>` | Dónde escribir la evidencia; `build/evidencia` por omisión |

> **Advertencia:** la herramienta usa el mismo identificador que la aplicación y el script la desinstala al terminar. Si la aplicación ya está instalada, el script se niega a continuar; con `--permitir-desinstalar` la desinstala primero y **se pierden sus datos locales**. Úsalo solo en un teléfono o emulador de pruebas.

El APK de la herramienta queda en `build/ensayo/`, no en la carpeta del APK de la aplicación.

### Evidencia que genera

Cada corrida escribe en `build/evidencia/` un Markdown con fecha y hora de la Ciudad de México, commit, modo, condiciones del dispositivo, una fila por arranque y el veredicto, más el logcat filtrado de cada arranque. `build/` no se versiona: copia a `docs/evidencia/` el Markdown de las corridas que deban conservarse. Los `.log` quedan fuera de Git por la regla `*.log`; consérvalos aparte si documentan un fallo.

### Cómo saber que el ensayo sí detecta fallos

Se comprobó provocando una pérdida: mientras corría el ensayo, justo después del primer cierre se borraron los datos de la app con `adb shell pm clear com.oviapp.ovimobile`. El script terminó con código `1` e informó «Se perdieron 19 operaciones acusadas antes del cierre: seq 1…19» y «El borrador desapareció». Evidencia: [`evidencia/ensayo-reinicio-20261119-140342-falla-inducida.md`](evidencia/ensayo-reinicio-20261119-140342-falla-inducida.md).

## Pruebas de host relacionadas

Corren con `flutter test`, sin teléfono:

| Archivo | Qué comprueba |
|---|---|
| `test/storage/restart_resilience_test.dart` | Encolar 20 veces la misma operación deja una sola fila, en secuencia, tras reabrir y en simultáneo (RNF-07, lado local). Una conexión nueva sin `close()` y una copia del disco de un proceso muerto conservan cola y borrador. Una transacción cortada a medias no deja operaciones parciales |
| `test/storage/account_separation_test.dart` | Separación por cuenta y conservación de pendientes al cerrar sesión (A-22) |
| `test/storage/local_store_controller_test.dart` | Apertura y cierre del almacén al cambiar de sesión, incluida la secuencia A → B → A |
| `test/storage/migrations_test.dart` | Migraciones, incluida una que falla a la mitad sin perder pendientes |
| `test/api/operation_receipts_test.dart` | Consulta del acuse (`GET sync/operations/{operation_id}/`, ADR-005) con respuestas simuladas: acuse existente en cada estado, 404 genérico, consulta fallida (sin conexión, tiempo agotado, 401, 429, 5xx) y acuses fuera de contrato o de otra operación, que no se aplican |
| `test/ranches/pending_ranch_creation_receipts_test.dart` | Alta de rancho en duda: se consulta el acuse antes de reenviar; si existe se aplica sin enviar, solo con 404 se reenvía el mismo identificador y contenido, y si la consulta falla se conserva. La intención se guarda antes de enviar y vuelve tras un «reinicio del proceso» (otra instancia sobre el mismo almacén): respuesta perdida con el rancho creado, solicitud que nunca llegó y consulta caída. La consulta automática al volver aplica un acuse confirmado y nunca envía |
| `test/widgets/first_ranch_and_restart_test.dart` | Las dos comprobaciones anteriores recorridas desde la aplicación completa: una cuenta nueva llega desde la pantalla de acceso a «Crear rancho» y crea su primer rancho; el área de cuenta no abre el almacenamiento local ni concede permisos; y, tras desmontar la aplicación (también con el envío en vuelo) y volver a montarla, el acuse confirmado se aplica sin toques y sin reenviar; sin acuse solo se consulta, y el mismo identificador y contenido se reenvían cuando la persona retoma el alta. Sin autorización offline para el rancho nuevo, la confirmación del alta y la advertencia de coincidencia se muestran en «Acceso offline no disponible» y nunca a otra cuenta. Un rancho confirmado por su acuse entra a la sesión aunque la persona haya salido de «Cuenta y rancho» mientras se consultaba |
| `test/session/account_only_access_test.dart` | Una cuenta sin vínculos no obtiene permiso de entrada, acceso al almacenamiento ni acceso a ningún rancho, aunque el teléfono conserve una autorización offline |
| `test/people/pending_people_operations_test.dart` | Acciones sobre personas con resultado desconocido (ADR-005): la intención se guarda antes de enviar; al retomarla se consulta el acuse y solo con 404 se reenvía el mismo identificador y contenido; si la consulta falla se conserva; sobrevive a un «reinicio del proceso» y nunca se mezcla entre cuentas |
| `test/people/api_people_service_test.dart` | Rutas, métodos y cuerpos de invitaciones, vínculos, permisos y retiro contra el contrato, con respuestas simuladas; clasificación de cada estado HTTP |
| `test/widgets/people_page_test.dart`, `people_members_test.dart` y `own_invitations_test.dart` | «Personas» recorrida desde la aplicación completa con un servidor ficticio: habilitación por concesión y no por perfil (A-03), invitación pendiente sin acceso (A-01), confirmaciones, facultades dentro del perfil, retiro de un codueño solo por el dueño oficial, aceptación y rechazo, y acciones en duda |

Estas pruebas usan SQLite sin cifrar, dobles del almacén de claves, un doble en memoria del almacén de intenciones y un servidor ficticio; no sustituyen a las de dispositivo ni a una prueba contra OviAPI.

## Dispositivos ensayados

| Dispositivo | Android | Pruebas de integración | Ensayo debug | Ensayo release | Reinicio del dispositivo |
|---|---|---|---|---|---|
| Emulador «Medium Phone», x86_64, 3.82 GiB de RAM | 17 (API 37) | Pasan | Pasa | Pasa | **No concluyó** |
| Android 10 (API 29), el mínimo declarado | — | Sin probar | Sin probar | Sin probar | Sin probar |
| Teléfono físico | — | Sin probar | Sin probar | Sin probar | Sin probar |

El ciclo con `--reinicio-dispositivo` no concluyó en el emulador: tras `adb reboot` el emulador dejó de responder y el script terminó con código `2` a los 6 minutos. Los tres cierres forzados previos de esa corrida sí pasaron. Es una limitación de ese emulador ante el reinicio iniciado desde Android; la supervivencia de la clave al reinicio queda **sin verificar** y debe ensayarse en un teléfono físico.

## Registro de evidencia

| Fecha (Ciudad de México) | Base del código | Dispositivo | Comando | Resultado |
|---|---|---|---|---|
| 2026-11-19 14:10 | `755b5ba` más los cambios de MOB-003 aún sin commit | Emulador Android 17 | `dart run tool/verificar.dart --apk --dispositivo emulator-5554` | Código 0. Formato: 54 archivos sin cambios. Análisis: sin problemas. Host: 150 pasan, 1 omitida. Integración: 3 pasan. Ensayo debug: 3 cierres, 54 operaciones íntegras. APK de depuración compilado. [Evidencia](evidencia/ensayo-reinicio-20261119-141025-debug.md) |
| 2026-11-19 14:12 | Igual | Emulador Android 17 | `dart run tool/ensayo_reinicio.dart --dispositivo emulator-5554 --modo release` | Código 0. 3 cierres, 55 operaciones íntegras; un cierre cayó entre guardar el borrador y encolar. [Evidencia](evidencia/ensayo-reinicio-20261119-141217-release.md) |
| 2026-11-19 14:03 | Igual | Emulador Android 17 | Ensayo con `pm clear` provocado tras el primer cierre | Código 1, como se esperaba. [Evidencia](evidencia/ensayo-reinicio-20261119-140342-falla-inducida.md) |
| 2026-11-19 23:25 | `6610ada` más la protección compartida aún sin commit | Emulador Android 17, con una app instalada bajo `com.oviapp.ovimobile` que tenía 165 operaciones pendientes y su clave | `dart run tool/verificar.dart --dispositivo emulator-5554`, sin autorización | Código 2. «Protección del dispositivo»: detenido; no se lanzó ninguna prueba ni compilación. La app siguió instalada; la base y los dos archivos del almacén seguro conservaron la misma suma MD5; al reabrirla encontró las 165 operaciones y el borrador, sin inválidas |
| 2026-11-19 23:25 | Igual | Igual | `dart run tool/ensayo_reinicio.dart --dispositivo emulator-5554`, sin autorización | Código 2, sin compilar ni instalar; mismas sumas MD5 |
| 2026-11-19 23:30 | Igual | Igual | `dart run tool/verificar.dart --dispositivo emulator-5554 --permitir-desinstalar --apk` | Código 0. Mostró la advertencia de pérdida de datos y continuó: host 150 pasan y 1 omitida, integración 3 pasan, ensayo pasó, APK compilado |
| 2026-11-19 | `755b5ba` más los cambios de MOB-003 aún sin commit | Emulador Android 17 | Ensayo con `--reinicio-dispositivo` | Código 2: el emulador no volvió tras `adb reboot`. Sin verificar |

La prueba de host omitida es la comprobación opcional contra un OviAPI real (`test/integration/oviapi_health_test.dart`), que solo corre si se define `OVIAPI_TEST_BASE_URL`.

Al agregar una fila, anota el commit exacto y si el árbol tenía cambios sin commit; el Markdown de evidencia ya lo incluye.

## Condiciones de dispositivo para reproducir un fallo

Un fallo de persistencia depende del teléfono. Al reportarlo incluye todo lo siguiente; el ensayo ya lo recoge en su evidencia, así que basta adjuntar ese Markdown y sus `.log`.

| Dato | Cómo obtenerlo |
|---|---|
| Commit y cambios sin commit | `git rev-parse --short HEAD` y `git status --short` |
| Modo de compilación | debug, profile o release |
| Fabricante y modelo | `adb shell getprop ro.product.manufacturer` y `ro.product.model` |
| Versión de Android y nivel de API | `adb shell getprop ro.build.version.release` y `ro.build.version.sdk` |
| Arquitectura | `adb shell getprop ro.product.cpu.abi` |
| Emulador o físico | `adb shell getprop ro.kernel.qemu` |
| RAM total | `adb shell cat /proc/meminfo` (línea `MemTotal`) |
| Espacio libre | `adb shell df -h /data` |
| Pantalla y densidad | `adb shell wm size` y `adb shell wm density` |
| Tamaño de letra | `adb shell settings get system font_scale` |
| Idioma y zona horaria | `adb shell getprop persist.sys.locale` y `persist.sys.timezone` |
| Bloqueo de pantalla | Si el teléfono tiene PIN, patrón o huella, y si estaba desbloqueado al fallar |
| Cómo se cerró la app | Cierre forzado, deslizar desde recientes, reinicio, batería agotada o falta de espacio |

Además: el comando exacto, qué se esperaba, qué ocurrió y el logcat del momento:

```powershell
adb -s <serial> logcat -d -v time flutter:V AndroidRuntime:E *:S > fallo.txt
```

No incluyas datos reales de ranchos, animales o personas en un reporte: las pruebas y el ensayo solo usan datos sintéticos.

## Límites de lo comprobado

- Solo se ha ensayado en un emulador con Android 17. Falta Android 10, que es el mínimo declarado, y falta cualquier teléfono físico (RNF-01).
- No está verificado que la clave del almacén seguro sobreviva al reinicio del teléfono.
- El ensayo cierra el proceso con `force-stop`. No cubre batería agotada, falta de espacio ni reloj alterado, que el SRS 10.1 también pide para QA.
- La captura del ensayo es sintética y ocurre en la capa de almacenamiento, porque aún no existen formularios. Cuando existan, el ensayo debe repetirse sobre un formulario real.
- La parte de RNF-07 que depende del servidor (repetir un envío 20 veces, perder un acuse, procesar 1,000 pendientes en 5 minutos) no puede comprobarse hasta que exista la sincronización. La respuesta perdida del alta de un rancho sí se prueba en el host, con un servidor ficticio que lleva el registro de operaciones; no contra OviAPI, que todavía no expone `ranches/` ni `sync/operations/`.
- El almacén seguro de intenciones pendientes (`SecurePendingIntentStore`) no tiene prueba de integración en dispositivo ni ensayo de cierre del proceso con un alta de rancho en vuelo. El recorrido de «Crear rancho» tampoco se ha hecho en un emulador o teléfono: sin inicio de sesión real no hay forma de llegar a esa pantalla en la aplicación instalada.
- La protección contra pérdida de datos cubre `tool/verificar.dart` y `tool/ensayo_reinicio.dart`, no una ejecución directa de `flutter test integration_test`. Cerrar ese hueco requiere que las herramientas de prueba usen un identificador de aplicación distinto, lo que cambia la configuración de Gradle para todo el equipo; queda como decisión pendiente.
- No se ha compilado ni probado el APK de publicación de la aplicación; el ensayo en `release` usa la firma de depuración.
