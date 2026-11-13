# OviMobile

Aplicación móvil de **OviApp** para productores, encargados y veterinarios dentro de su ámbito autorizado, dentro del proyecto académico de la UAG.

Su propósito es facilitar la captura de información desde el rancho, incluso cuando la cobertura es limitada, y conservar los registros pendientes hasta recuperar conexión.

## Estado actual

Repositorio en preparación. Actualmente contiene documentación inicial; todavía no incluye un proyecto Flutter ejecutable, dependencias, pantallas ni pruebas automatizadas.

La aplicación está definida con **Flutter + Dart** y **SQLite** para persistencia local. Siguen pendientes las versiones, los dispositivos objetivo, la estructura local y los detalles de sincronización.

## Responsabilidades previstas

- Consultar el inventario y la ficha de cada animal.
- Capturar nacimientos, parentesco, fotografías y pesajes incluidos en el alcance.
- Registrar los eventos sanitarios autorizados.
- Consultar dietas, estados de los animales y avisos de destete.
- Conservar capturas pendientes y sincronizarlas automáticamente al recuperar conexión.
- Distinguir lo guardado en el dispositivo de lo confirmado para el rancho.

El trabajador participa en un único rancho y opera en las secciones autorizadas por su dueño. Las funciones concretas de la primera entrega deben cerrarse en la documentación del proyecto.

## Reglas que guían la experiencia

- El productor no modifica directamente un nacimiento una vez registrado; solicita la corrección a la asociación con evidencia.
- El alta directa de nacimientos corresponde al mismo mes calendario; el tratamiento exacto de capturas offline al cierre sigue pendiente.
- Un destete parcial mantiene a la madre en lactancia hasta que todas sus crías hayan sido destetadas.
- Las capturas pendientes se conservan hasta recuperar conexión, con límites y recuperación aún por especificar.
- El orden de conflictos y la revocación de acceso en dispositivos desconectados requieren definición antes de implementar.

Estas reglas resumen el diseño vigente. Consulta sus detalles y excepciones en [OviDocs](https://github.com/OviApp-UAG/OviDocs).

## Integración y primera entrega

La aplicación consumirá la API REST de [OviAPI](https://github.com/OviApp-UAG/OviAPI), construida con Python y Django REST Framework, sobre HTTPS. La API centraliza autenticación y autorización RBAC con permisos por rancho; el móvil conservará en SQLite los datos locales de las operaciones offline que se acuerden. PostgreSQL y Amazon S3 son los almacenes centrales gestionados por la API.

La demostración académica utilizará datos de prueba y contempla nacimientos, fórmulas de dietas, estados de las borregas y KPIs. La distribución de escenarios entre móvil y web y la lista final de funciones siguen pendientes.

## Desarrollo y colaboración

Las instrucciones de instalación, configuración y ejecución se incorporarán cuando exista una implementación y se definan sus dependencias.

Trabaja en una rama para cada cambio y presenta un pull request con el requisito relacionado, el propósito y la validación realizada. Antes de implementar sincronización, consulta las decisiones pendientes sobre tiempo, conflictos y envío parcial de fotografías.

## Repositorios del proyecto

| Repositorio | Responsabilidad | Tecnología indicada |
| --- | --- | --- |
| [OviDocs](https://github.com/OviApp-UAG/OviDocs) | Contexto, requisitos, modelos y decisiones del proyecto | Markdown y fuentes documentales |
| [OviAPI](https://github.com/OviApp-UAG/OviAPI) | Reglas de negocio, permisos y acceso compartido a los datos | Python + Django REST Framework |
| [OviWeb](https://github.com/OviApp-UAG/OviWeb) | Interfaz web de la asociación ganadera | React + TypeScript + Vite |
| [OviMobile](https://github.com/OviApp-UAG/OviMobile) | Captura y consulta desde el dispositivo del productor o encargado | Flutter + Dart; SQLite local |
