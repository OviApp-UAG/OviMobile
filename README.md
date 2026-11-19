# OviMobile

Aplicación móvil de OviApp para productores, trabajadores y veterinarios autorizados. Base generada con **Flutter 3.50.0 y Dart 3.14.0**, con proyectos nativos de Android e iOS.

## Qué incluye

- Entrada en lib/main.dart y aplicación/pantalla de bienvenida en lib/app.dart.
- Tema Material y nombre visible OviApp.
- Análisis estático y una prueba de arranque de la interfaz.
- Android 10 como mínimo (API 29), conforme al SRS, y permiso de internet.
- Archivos de dependencias, bloqueo y wrappers de Gradle para compartir el proyecto.

La entrada normal `lib/main.dart` muestra la bienvenida y no incluye el flujo de autenticación simulado. La captura, SQLite, conexión a la API, autenticación real, permisos y sincronización siguen pendientes.

## Demostración de MOB-004

Para abrir los formularios simulados, usa el punto de entrada de desarrollo con datos ficticios:

```powershell
flutter run --target lib/main_dev.dart -d <id-del-dispositivo>
```

El acceso admite correo o teléfono internacional con `+` y código de país. El registro lleva a la verificación simulada de correo y teléfono con el código `123456`. La demostración no crea cuentas ni sesiones y no envía mensajes. El alta real queda pendiente de API-005 y del aviso de privacidad versionado. Usa `lib/main.dart` para cualquier compilación distribuible; `lib/main_dev.dart` se reserva para desarrollo y pruebas.

## Demostración de MOB-005

Usa la misma entrada de desarrollo. Desde «Iniciar sesión» abre «Recuperar cuenta». Para el otro recorrido, abre «Demostrar cambio de contacto» desde la bienvenida.

- Recuperación con `cuenta@example.invalid` y una nueva frase ficticia de 15 a 128 caracteres. La pantalla muestra el mismo mensaje para cualquier identificador de formato válido.
- Cambio de contacto con la frase ficticia `frase de acceso ficticia`, segundo factor `654321` y un contacto nuevo ficticio como `nuevo@example.invalid` o `+12025550123`.
- El operador de la demostración obtiene el código de cada desafío en la consola de `flutter run` en modo debug, bajo «MOB-005 · Evidencia ficticia». Esa consola es el canal de prueba separado de la pantalla pública. Usa solo datos ficticios.

Estos recorridos usan datos de ejemplo en memoria. La recuperación y el cambio reales, las notificaciones, el canal oficial de soporte y la conservación de pendientes dependen de su integración.
Para recuperación, el simulador aplica una espera de 60 segundos y cinco solicitudes por hora por ejecución de desarrollo, incluso si se cierra y vuelve a abrir la pantalla. La aplicación real requiere límites del servidor por cuenta y origen. La entrega de evidencia y el uso del código de respaldo según el caso dependen de API-007.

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

## Comprobaciones

El análisis y la prueba de interfaz pueden ejecutarse sin teléfono ni SDK Android:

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

## Estructura

```text
lib/main.dart       Arranque
lib/main_dev.dart   Entrada a la demostración de MOB-004
lib/app.dart        Aplicación, tema y pantalla inicial
lib/auth/           Formularios, interfaces de servicio y simulador de desarrollo
test/app_test.dart  Prueba de arranque
test/auth_test.dart Pruebas de acceso y verificación simulados
android/            Proyecto nativo, Android 10+, wrappers de Gradle
ios/                Proyecto nativo de iOS
pubspec.yaml        Dependencias y versión de la aplicación
pubspec.lock        Dependencias resueltas; conservar en Git
```

Se mantiene material_ui, usado por la plantilla oficial de esta versión de Flutter. No mezcles tipos de material_ui con los del antiguo flutter/material.dart. Referencia: [migración de los componentes Material](https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui).

## Integración y colaboración

El móvil consumirá [OviAPI](https://github.com/OviApp-UAG/OviAPI) por HTTPS. SQLite se incorporará como almacenamiento local según las reglas de cola, permisos y acuses del [SRS de OviDocs](https://github.com/OviApp-UAG/OviDocs/blob/main/requerimientos/REQUERIMIENTOS.md). La pantalla inicial no guarda datos ni realiza llamadas a la API.

Las claves, rutas locales, cachés y firmas quedan excluidas de Git. Conserva pubspec.lock, .metadata y los wrappers de Gradle. Trabaja en una rama por cambio y abre un PR hacia testing conforme al flujo del equipo.
