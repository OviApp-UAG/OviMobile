# Preparación del demo móvil

La auditoría reprodujo un HTTP 500 de registro en OviAPI `testing` `247b16e` y `a348bf3`. Para el entorno local de esta guía se utiliza la revisión consolidada indicada abajo. Consulta el [reporte de congelación](REVISION_UX_CAMPO.md#auditoría-de-congelación) antes de cambiar el servidor de la demostración.

Usa la revisión `20a4eb544c83316ec69f5f9fb1cb3fcffd401f61` de OviAPI con una base PostgreSQL exclusiva para cuentas y expedientes sintéticos. Sigue el arranque y la verificación inicial documentados por OviAPI. Para este APK, arranca Django en `127.0.0.1:54742` y configura `DJANGO_ALLOWED_HOSTS` con `127.0.0.1,localhost,10.0.2.2`. El emulador llega al equipo anfitrión por `10.0.2.2`. [Arranque local de OviAPI](../../OviAPI/docs/CONSOLIDACION_TESTING.md)

## Compilar para el emulador Android

Desde OviMobile, con Flutter y el SDK de Android configurados.

```powershell
flutter build apk --debug --no-pub `
  --dart-define=OVIAPI_BASE_URL=http://10.0.2.2:54742 `
  --dart-define=OVI_PRIVACY_NOTICE_VERSION=aviso-demo-sintetico `
  '--dart-define=OVI_PRIVACY_NOTICE_TEXT=Aviso del entorno sintético de demostración local.' `
  --dart-define=OVIAPP_AFFILIATION_TERMS_VERSION=afiliacion-demo-sintetica
```

El APK de la auditoría quedó en `build/app/outputs/flutter-apk/OviMobile-presentacion-candidato.apk`. Desde el emulador, antes de iniciar sesión, verifica que `http://10.0.2.2:54742/api/v1/health/` responda con la API de demostración activa. La base temporal usada para las pruebas automatizadas se cierra al terminar cada ensayo. Prepara la base y los datos del demo antes de presentarlo.

El aviso y las condiciones deben coincidir con los valores del servidor. Esos textos son exclusivos del ambiente sintético. Para un teléfono físico genera otro APK con la URL HTTPS del despliegue de demo confirmado y sus textos aprobados. No agregues la ruta de salud a la URL base. Comprueba que `GET /api/v1/health/` responde en el entorno elegido.

Para precargar el acceso de una cuenta sintética de rancho, pasa `OVI_DEMO_RANCH_LOGIN` y `OVI_DEMO_RANCH_PASSWORD` en un JSON privado mediante `--dart-define-from-file`. La persona solo toca **Iniciar sesión**. Estos valores quedan accesibles en el APK, así que usa una cuenta exclusiva para la demo y mantén el JSON fuera de Git. El registro y las compilaciones sin esos valores conservan los campos vacíos.

## Cuentas y datos para el recorrido

- Registra dos cuentas con correos `@example.test` y teléfonos reservados para pruebas. Usa contraseñas temporales de comprobación fuera del repositorio. Verifica los teléfonos con el transporte de consola de OviAPI local y `DEBUG=true`. Login admite el contacto que se verificó.
- Usa una cuenta dueña con un rancho de prueba. Con la segunda cuenta, recibe una invitación enviada a su teléfono verificado. Comprueba rancho, perfil y permisos al entrar. Para operación offline, configura un PIN en el dispositivo de demo y abre una vez el contexto autorizado estando conectado.
- Carga los catálogos de raza y color en la base de demo. Para mostrar un parto actual, usa una hembra del rancho y una gestación confirmada autorizada. Para marcar el resultado como completo, comprueba también la evidencia requerida para ese registro.
- Para mostrar publicación con fotos o el mecanismo de dictamen, prepara almacenamiento privado y una afiliación o acreditación sintética según corresponda. Los PDF solo demuestran la integración de archivos y permisos, sin acreditar un dictamen profesional ni recomendar una dieta.

## Comprobaciones en un teléfono físico

1. Instala un APK con la URL HTTPS del demo. Usa un equipo de pruebas para evitar sustituir sesiones o registros de otra instalación.
2. Inicia sesión en la cuenta sintética. Abre una revisión autorizada que requiere evidencia. Selecciona una imagen de prueba y vuelve a OviMobile. Verifica que el selector pueda cancelarse y que volver del selector conserve la protección de la sesión.
3. Confirma la carga desde la app. Comprueba el acuse y que el mismo registro muestra el estado del archivo al abrirlo otra vez. Repite el caso autorizado de selección y carga de PDF con el veterinario de prueba. Un fallo de red debe mantener un resultado pendiente o indicar el motivo para reintentar.
4. Con una concesión válida, guarda un peso sin red. Cierra la app, vuelve a abrirla y comprueba que el peso se conserva. Reconecta y comprueba un único registro confirmado. Cambia al segundo rancho o perfil y verifica que allí se muestran solo sus propios datos.
5. Revisa los formularios con texto ampliado y TalkBack. Comprueba la legibilidad en condiciones de campo.

## Límites del candidato

Consulta los resultados concretos de esta entrega en [REVISION_UX_CAMPO.md](REVISION_UX_CAMPO.md) y el estado por issue en la [matriz de demo](MATRIZ_DEMO_MOBILE.md).
