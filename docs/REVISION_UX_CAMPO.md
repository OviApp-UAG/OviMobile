# OviMobile · Revisión de la experiencia de campo

## Auditoría de congelación

**La congelación con OviAPI `testing` queda bloqueada.** `POST /api/v1/auth/register/` devolvió HTTP 500 en `247b16e4af30fd44a20a1ec81e0032104032c774` y `a348bf37e300e2ee8d4f47cb32041d13cdfcfb92`. `register_account` llama a `_demo_email_verification_enabled`, que esas revisiones ya no definen. El ensayo usa la ruta normal de Mobile, con verificación de contacto activa. Se conserva `20a4eb544c83316ec69f5f9fb1cb3fcffd401f61` como referencia de la demostración local. Los ensayos usaron copias extraídas de los commits y PostgreSQL con datos sintéticos.

| Prioridad | Hallazgo | Resultado |
| --- | --- | --- |
| P0 | Retiro de un vínculo mientras hay una concesión offline vigente | Mobile vuelve a comprobar cuenta, dispositivo y permisos antes de entregar la cola al recuperar conexión. Las pruebas focalizadas cubren retiro, rechazo definitivo de sesión y caída de red. |
| P0 | Un cobro o abono con resultado incierto podía reemplazarse con otro identificador | El cliente conserva la intención por cuenta y rancho al salir y volver a Finanzas en el mismo proceso, bloquea nuevas capturas y consulta el acuse antes de reenviar. Sigue pendiente probar una escritura financiera incierta tras cerrar el proceso y extender la recuperación a ajustes. |
| P1 | La selección de rancho se perdía al reiniciar sin red | Se guarda en la sesión protegida. Al restaurar en línea solo se conserva si el vínculo sigue autorizado. |
| P1 | Un peso guardado podía tardar en aparecer en Sincronización | La captura vuelve a leer la cola después de confirmar la escritura en SQLite. La interfaz sigue marcando el registro como pendiente hasta recibir un acuse del servidor. |
| P1 | El alta de ovinos sin foto devolvía HTTP 400 | Se declara la fotografía faltante en el contrato, se usa el campo `edad` cuando corresponde y se admite omitir la filiación. Contra la API de referencia se verificaron alta idempotente, búsqueda y ficha. |
| P1 | Caja no leía la respuesta de OviAPI y varias escrituras financieras enviaban campos incompatibles | Se corrigieron el informe, las versiones de periodo y de asiento, y el cuerpo de abonos y ajustes. La pantalla usa la versión actual del periodo y muestra confirmaciones legibles. |
| P1 | Ofertas permitía elegir una audiencia externa que OviAPI rechaza | La pantalla limita el anuncio a la asociación. Publicación con custodia privada y edición de borradores incompletos requieren validación o trabajo adicional. |
| P2 | Ajustar permisos de codueño usaba la concesión de retiro | La interfaz usa la concesión que OviAPI exige para editar y conserva las reglas del dueño oficial. |
| P3 | El encabezado de tareas del inventario queda pegado al borde | Conservado para evitar un cambio visual cosmético durante la congelación. |

La revisión independiente contrastó los 41 issues de GitHub, 18 abiertos y 23 cerrados, con la matriz, el código y los contratos. La inspección de seis renders sintéticos previos cubrió acceso, incorporación, Inicio, inventario, ficha y selección de rancho. Quedan la revisión física bajo el sol y con TalkBack. El alcance excluye MFA, recuperación y cambios de credenciales. G-02 conserva la comprobación de acreditación y del documento de la versión exacta.

### Contratos comprobados en la revisión final

- Con `20a4eb5`, el cliente registró una cuenta sin rancho, verificó su teléfono, creó un rancho, invitó a otra cuenta y releyó su vínculo y sus permisos tras aceptar.
- El mismo ensayo guardó un ovino y una aplicación sanitaria. Repitió cada petición con su identificador original y releyó un único registro. También consultó el egreso, el informe de caja, preparó, cerró y reabrió el periodo y verificó un XLSX.
- Se envió una solicitud de afiliación y se releyó como pendiente, compartiendo únicamente las secciones institucionales. El directorio y la lista de integrantes funcionaron con el contrato real.
- Se consultaron los catálogos de perfiles y fórmulas y el listado de ofertas. Siguen pendientes la comparación de sustituciones, la asignación y reevaluación nutricional, la resolución institucional, el destete completo y la publicación con evidencia privada. Los ensayos de permisos y selección de rancho a nivel de widgets no sustituyen una prueba física.
- `flutter analyze` terminó sin hallazgos. La suite final contra PostgreSQL y OviAPI consolidada registró 3,157 pruebas aprobadas y un caso omitido que necesita acceso a la bitácora de OTP sintético. Ese caso se ejecutó por separado y pasó con la misma revisión. La suite también incluye la integración de parto, reapertura de SQLite y confirmación de la genealogía.
- Tras la corrección del aviso de sincronización al guardar un peso, `flutter analyze` volvió a quedar limpio y pasaron 263 pruebas focalizadas de pesos, sincronización e inventario. `git diff --check` pasó.
- Se compiló `build/app/outputs/flutter-apk/OviMobile-presentacion-candidato.apk`. Se verificaron firma de depuración, URL `http://10.0.2.2:54742`, aviso y condiciones sintéticos y ausencia de las entradas de instrumentación. SHA-256 `a7c3462dc8f7e2ed8bdfda37c822a45251e417bd27e10e6bc4b69d08071eb93d`.

### Ensayo de cierre y sincronización en Android

En Android 36 con la URL del APK y OviAPI `20a4eb5`, la cuenta productora volvió a abrir una ficha guardada sin red, capturó 41.25 kg y vio el peso «En dispositivo». El ensayo cerró el proceso y volvió a abrir la app con la red todavía deshabilitada. Tras desbloquear con el PIN nativo, el peso seguía pendiente. Al recuperar la conexión, Mobile mostró «Confirmado» y PostgreSQL tenía una sola medición y un solo acuse confirmado. Pasaron las dos fases instrumentadas del ensayo. La prueba se realizó en un emulador aislado.

## Candidato para la presentación

- `testing` local y `origin/testing` coincidieron en `8acdf12281e2f1b36b807fe8ed912880911d46ab` después de descargar la rama. El árbol traía cambios del rediseño anterior y se conservó. La descarga no trajo commits nuevos ni conflictos.
- La API de referencia es `20a4eb544c83316ec69f5f9fb1cb3fcffd401f61`. Se usó PostgreSQL temporal y se repitieron los ensayos con una copia extraída de ese commit para preservar el trabajo externo en OviAPI. [Consolidación](../../OviAPI/docs/CONSOLIDACION_TESTING.md) · [Cobertura de contratos](../../OviAPI/docs/COBERTURA_CONTRATOS_TESTING.md) · [ADR-API-042](../../OviAPI/docs/ADR-API-042.md)
- El demo incluye registro, verificación inicial de contactos, inicio de sesión y operaciones propias del rancho según su permiso. Quedan fuera MFA, recuperación y cambios de credenciales/contacto. Las acciones que ya exigen MFA conservan ese requisito.
- La [matriz de demo](MATRIZ_DEMO_MOBILE.md) cruza los 41 issues con requisitos y contratos. El estado de GitHub y la evidencia del candidato se registran en columnas distintas. La [configuración del APK](DEMO_MOVIL.md) describe el entorno local y las pruebas pendientes en dispositivo.

Los cambios abarcan `lib/auth`, `lib/session`, `lib/people` y la entrada de Cuenta para acceso, roles e invitaciones. Los recorridos de campo y negocio se concentran en `features/births`, `genealogy`, `features/diets`, `features/commercial`, `features/finances` y `features/exports`. `lib/main.dart` y el selector Android conectan esos servicios con el arranque real. Los frentes coordinados fueron exploración de contratos e issues, arquitectura de sesión, desarrollo de campo y de negocio, revisión independiente y revisión visual.

## Fuentes

Se revisaron la [guía del proyecto](../../OviDocs/proyecto/GUIA_OVIAPP.md), los [requerimientos](../../OviDocs/requerimientos/REQUERIMIENTOS.md), las [reglas de negocio](../../OviDocs/requerimientos/REGLAS_DE_NEGOCIO.md), los [criterios de aceptación](../../OviDocs/requerimientos/ACEPTACION.md), los [contratos de la API](../../OviDocs/arquitectura/CONTRATOS_API.md), el [modelo de datos](../../OviDocs/arquitectura/MODELO_DE_DATOS.md), los [diagramas](../../OviDocs/diagramas/README.md) y la [definición del producto](../../OviDocs/fuentes/DEFINICION_PRODUCTO_2026-11-15.md). Se contrastaron los flujos con el código local de OviAPI. La presencia de una ruta en esa copia no acredita su despliegue.

## Trazabilidad por flujo

| Flujo | Superficie revisada | Decisión o límite |
| --- | --- | --- |
| Cuenta, permisos y rancho | Inicio de sesión, desbloqueo, alta, verificación inicial, incorporación, bandeja de invitaciones y selector de rancho | Una cuenta sin rancho usa un área de incorporación. La verificación envía el código al contacto que devuelve el perfil propio. Los perfiles solo en línea requieren sesión y permisos revalidados más el desbloqueo local. La invitación muestra rancho y perfil. La representación del servidor omite el nombre de quien invita. |
| Inicio y contexto | Inicio, navegación principal, contexto del rancho | Las tareas de campo autorizadas aparecen antes de las consultas administrativas. La acción para cambiar de rancho abre el selector existente. El estado de sincronización corresponde a la cuenta y al rancho activos. |
| Inventario y mediciones | Búsqueda, filtros, lista, ficha, registro de peso, corrales, destete y estado de inventario | La búsqueda y la identidad operativa aparecen primero. Se conserva el folio visible y se muestran las acciones frecuentes antes de los datos secundarios. La captura de peso precede a los hitos. Se mantienen las reglas y permisos de corrales y destete. |
| Reproducción y evidencias | Captura de parto, correcciones, genealogía, revisión de registros y adjuntos | La ficha consulta gestaciones, partos y relaciones autorizadas. La captura se prepara con conexión y puede continuar con la concesión offline vigente. El adjunto de evidencia requiere un registro y propósito autorizados. Sigue pendiente iniciar todas las correcciones desde el contexto real del expediente. |
| Sincronización y almacenamiento | Estado inicial, desbloqueo local, cola y conciliación | Se conserva la distinción entre guardado en el teléfono, en revisión y confirmado por el servidor. Los controles de desbloqueo y vigencia de la descarga siguen siendo necesarios para trabajar offline. |
| Operación complementaria | Exportación, indicadores, nutrición, finanzas, transferencias y ofertas | Exportación consulta el manifiesto y el acceso temporal de un XLSX y verifica sus bytes. Finanzas reconoce las categorías y la contraparte del contrato. Los dictámenes enlazan al PDF privado de la versión exacta. Las ofertas seleccionan por folio y separan borrador, carga y publicación. Quedan recorridos que requieren almacenamiento privado o acreditación. |

## Accesibilidad

El tema compartido utiliza texto de cuerpo de 16 sp y mínimos de 48 dp para los botones principales del sistema de diseño. Se conservan las etiquetas operativas y los indicadores de estado con texto. En la paleta revisada, el texto principal de los botones sobre el verde da aproximadamente 7.5:1 y el texto secundario sobre el fondo claro da 5.4:1. Estas son mediciones de color del código. La legibilidad física bajo el sol, el recorrido con TalkBack y la revisión de todas las pantallas con texto ampliado quedan pendientes.

## Requisitos y límites de implementación

| Requisito | Entrada o implementación de Mobile | Permiso o condición | Estado del recorrido |
| --- | --- | --- | --- |
| RF-01 · Cuenta | `auth`, sesión y pantalla de bloqueo | Cuenta personal, verificación según el servidor y bloqueo local con credencial del dispositivo | Registro, inicio y verificación inicial conectados. La entrega externa requiere infraestructura configurada. Recuperación fuera del demo. |
| RF-02 · Rancho y afiliación | Incorporación, Cuenta y rancho, `affiliations` | Cuenta apta para crear. La afiliación requiere el permiso correspondiente en el rancho. | Incorporación y selección revisadas. La atención institucional corresponde a Web. |
| RF-03 · Consulta institucional | OviWeb | Vínculo y perfil institucional | Fuera de Mobile. |
| RF-04 · Invitaciones y permisos | Incorporación, `people`, permisos efectivos de sesión | Teléfono verificado para recibir invitaciones y autorización del servidor al aceptar | Bandeja conectada. Queda mostrar quién invita y comprobar revocación de punta a punta. |
| RF-05 · Ficha e identificación | Lista de ovinos, ficha, alta, identificadores | `animals.view` para consulta y permiso de captura para el alta | Lista y ficha revisadas. El módulo de identificación física requiere completar su entrada contextual. |
| RF-06 · Partos y crías | `features/births` y ficha | Ámbito de rancho, permiso de captura y condiciones de gestación y corte | La ficha aporta el contexto real. Preparar el formulario al abrirlo requiere red. |
| RF-07 · Correcciones y alta extemporánea | Solicitudes, `features/corrections`, revisiones y evidencias | `correction.request`, contexto del expediente y permisos sobre evidencia | Consulta y detalle revisados. El recorrido desde un parto autorizado sigue pendiente. |
| RF-08 · Eventos, sanidad y corral | Ficha, sanidad, corrales y herramientas de campo | Permisos de cada actividad y del rancho activo | La ficha conserva el folio para iniciar una captura sanitaria y abre la cartilla con `health.read`. La cartilla se consulta en línea. Corral y eventos conservan sus controles. |
| RF-09 · Dietas | `features/diets` | `nutrition.view`, `nutrition.manage` o `nutrition.validate`, según acción | Existe UI y parte del contrato local. Queda acreditar flujos de revisión y asignación con los permisos reales. |
| RF-10 · Indicadores | Inicio e indicadores | Rancho activo. Los económicos requieren `finance.view`. | Consulta existente en línea. |
| RF-11 · Destete | Herramientas de campo y configuración | Política del rancho y permiso de configuración o captura | Contratos revisados estáticamente. |
| RF-12 · QR | Sin entrada | Excluido de esta versión en el SRS | Fuera del alcance comprometido. |
| RF-13 · Portabilidad | Exportación de Mobile e importación de Web | `export.read_allowed`, `export.execute` y permiso de cada sección. La copia local necesita una descarga vigente. | Se comprobó un XLSX con acceso temporal y SHA-256 contra OviAPI. Los conjuntos de varias partes quedan pendientes. |
| RF-14 · Operación offline | Bloqueo, autorización en dispositivo, cola y sincronización | Credencial local, permiso específico, concesión vigente y cuenta/rancho correctos | Las sesiones solo en línea abren su área con revalidación y PIN, sin abrir la base local. ADR-007 necesita integrar el escritor y validar la vigencia, la cobertura y los permisos de lecturas antes de activar copias. |
| RF-15 · Edad, hitos y evaluación | Ficha, pesos y `features/reproductive_evaluations` | Permisos de consulta, medición y evaluación profesional | Captura de peso revisada. El módulo de evaluación carece de recorrido productivo completo. |
| RF-16 · Inventario | Lista de animales y herramientas del rancho | Permiso de consulta del rancho | La lista prioriza búsqueda e identidad y conserva controles de inventario. |
| RF-17 · Mortalidad | Registro de muerte y salidas | Permiso de mortalidad y reglas de rectificación | Registro existente. Falta acreditar anulación y rectificación desde un movimiento real. |
| RF-18 · Finanzas | Inicio y `features/finances` | Permisos de consulta y operación. Las acciones sensibles requieren reautenticación reciente. | La app solicita confirmar la contraseña para las acciones que la requieren. El cierre y la reapertura necesitan un ensayo específico. |
| RF-19 · Resoluciones | OviWeb | Perfil institucional y acceso al expediente | Fuera de Mobile. |
| RF-20 · Genealogía | `genealogy` y datos de parentesco de la ficha | Lectura limitada por el contexto autorizado | La ficha abre la genealogía devuelta por OviAPI y conserva la distinción entre filiaciones. |
| RF-21 · Oferta comercial | Inicio, Cuenta y rancho, `features/commercial` | Permisos `movement.*` por acción, rancho, afiliación y foto autorizada; publicación del dueño | Selección por folio, carga de foto y publicación conectadas. Pendientes de ensayo real con custodia privada y de completar edición y consulta paginada. |

## Dependencias del entorno

- El registro usa el aviso de privacidad configurado para Mobile. La API consolidada admite entrega por consola únicamente con `DEBUG` local. El entorno publicado requiere su propio proveedor de SMS/correo. La recuperación queda fuera de la demostración.
- El selector de imágenes se conectó en Android. La selección nativa, la vista previa y la entrega de un archivo real deben comprobarse juntas en un dispositivo de pruebas.
- La aplicación necesita la URL base de OviAPI al compilar. La rama Git de Mobile y el servidor de la API son decisiones de configuración independientes.

## Evidencia del rediseño anterior

- El análisis de Flutter terminó sin hallazgos y la suite de host pasó los 3.131 casos con una instancia local de OviAPI y una base temporal. La comprobación HTTP adicional cubrió inicio de sesión, perfil, inventario, cartilla sanitaria y el acuse de una operación de sincronización.
- La compilación del APK de depuración terminó correctamente con el selector nativo de Android. Para ejecutar una versión conectada, la compilación debe recibir la URL base del entorno mediante `OVIAPI_BASE_URL`.
- Se renderizaron y revisaron incorporación, Inicio y Cuenta y rancho con datos de prueba. La suite de widgets también cubre tamaños táctiles, semántica y presentación con escalado de texto hasta 200 % en los casos de accesibilidad ejecutados.
- La validación contra el entorno publicado, el selector nativo en un dispositivo, la lectura bajo el sol y el recorrido con TalkBack siguen pendientes.

## Validación del candidato de presentación

- La suite de host contra OviAPI consolidada pasó 3,143 casos. El caso que necesita la bitácora local de códigos se omitió en la suite y pasó por separado contra la misma instancia. Flutter terminó el análisis sin hallazgos.
- La incorporación real cubrió registro, inicio, código de teléfono, cuenta sin rancho, alta idempotente, invitación y aceptación. El cliente consultó los permisos después de aceptar.
- Finanzas confirmó reautenticación y creación y relectura de un egreso. La exportación de un XLSX usó un acceso temporal y comprobó la huella del archivo.
- La prueba de partos reabrió la cola SQLite tras guardar, entregó la operación, consultó su acuse y releyó el parto y el parentesco de la cría. La evidencia de este caso quedó pendiente según OviAPI. La repetición contra la copia exacta de la API también validó la carga de la ficha mediante `ApiAnimalService`.
- Hubo también comprobaciones directas de HTTP para cartilla, inventario, aislamiento entre ranchos, indicadores, finanzas y ofertas. Estas comprobaciones verifican las operaciones ejercitadas en la API. Quedan los ensayos de interfaz con custodia privada y los recorridos que figuran como parciales en la matriz.
- Se inspeccionaron renders de acceso, incorporación, Inicio y Cuenta y rancho con datos sintéticos. Las guías automatizadas cubrieron tamaños táctiles, semántica y escalado hasta 200 % en los escenarios ejecutados.
- Después de ajustar la navegación de las invitaciones a los permisos canónicos, pasaron 404 casos focalizados con personas y acceso, incluido el render de acceso, incorporación, Inicio, selección de rancho, inventario y ficha.
- La prueba de Android detectó que el cliente rechazaba una ficha válida cuando la API devolvía un faltante inferido sin fecha, motivo o responsable. La ficha ahora admite esa representación únicamente cuando corresponde a un faltante pendiente sin declaración. Esto permite mostrarla y guardarla sin inventar el motivo ni la fecha. Pasaron 105 pruebas focalizadas de inventario, ficha y permisos con ese cambio y el análisis estático quedó limpio.
- En Android 36 con PIN nativo, la cuenta productora abrió la ficha, dejó una copia en SQLite, volvió a consultarla con la red deshabilitada y guardó un peso de 41.25 kg. Al recuperar conexión, la app mostró el peso confirmado. PostgreSQL conservó un único peso y un único acuse confirmado. La reapertura de la cola se ejercitó en el ensayo de parto. Queda probar el reinicio de la app durante una captura de peso en teléfono físico.
- Se compiló `build/app/outputs/flutter-apk/OviMobile-demo-emulador.apk` y se verificaron la firma de depuración, la URL `http://10.0.2.2:54742` y las versiones sintéticas del aviso y los términos dentro del binario. SHA-256 `328742245385141892b76fa06d4b3af1a8634f702119a7ce83f31cd45fa40f3f`.

La verificación y recuperación histórica de API están documentadas en los informes de OviAPI. En la validación local actual no se demostró un defecto de servidor que bloquee alta, invitación, registro de parto o exportación de un archivo. Los catálogos de raza y color deben sembrarse en un ambiente vacío. La custodia de fotos y PDF necesita un proveedor privado activo. La descarga ADR-007 requiere completar la validación de cobertura y caducidad en el cliente.

El APK permite preparar una presentación en el emulador con los recorridos acreditados. El cierre funcional de todos los módulos requiere aún ensayar alta de ovinos, destete, captura sanitaria, afiliaciones, asignación y reevaluación nutricional, y publicación con evidencia desde la aplicación. Para producción también quedan la prueba en un dispositivo físico, el transporte real de SMS y correo, y la URL HTTPS del entorno aprobado.
