# Ensayo de cierre y reinicio durante una captura

- Fecha y hora: 2026-11-19 14:10:25 (hora de la Ciudad de México, UTC−06:00; sin horario de verano desde 2022)
- Commit: `755b5ba`; cambios sin commit: sí (4 archivo(s) con cambios sin commit)
- Modo de compilación: debug
- Herramienta: `tool/restart_rehearsal/main.dart` (paquete `com.oviapp.ovimobile`)
- Ciclos de cierre forzado: 3; reinicio del dispositivo: no
- Comando: `dart run tool/ensayo_reinicio.dart --dispositivo emulator-5554 --ciclos 3 --modo debug`

## Condiciones del dispositivo

| Dato | Valor |
|---|---|
| Serial | `emulator-5554` |
| Fabricante (ro.product.manufacturer) | Google |
| Modelo (ro.product.model) | sdk_gphone64_x86_64 |
| Android (ro.build.version.release) | 17 |
| Nivel de API (ro.build.version.sdk) | 37 |
| ABI (ro.product.cpu.abi) | x86_64 |
| Emulador (ro.kernel.qemu / ro.boot.qemu) | sí (ro.kernel.qemu=1, ro.boot.qemu=1) |
| RAM total (/proc/meminfo) | 3.82 GiB (4005312 kB) |
| Espacio en /data (df -h /data) | libre 7.6G de 10G (usado 21%) |
| Pantalla (wm size) | Physical size: 1080x2400 |
| Densidad (wm density) | Physical density: 420 |
| Escala de fuente (settings get system font_scale) | 1.0 |
| Idioma (persist.sys.locale / ro.product.locale) | en-US |
| Zona horaria (persist.sys.timezone) | GMT |

## Arranques

Cada arranque verifica lo acusado antes del cierre anterior y, salvo el último, vuelve a capturar y se cierra en plena captura.

| Arranque | Esperadas (acusadas antes del cierre previo) | Encontradas | Inválidas | Borrador al arrancar | Cierre de este arranque | Acusadas antes de este cierre | Última línea antes del cierre | Resultado |
|---|---|---|---|---|---|---|---|---|
| 1 | 0 | 0 | 0 | ausente | cierre forzado (am force-stop) | 19 (seq 1…19) | `ENCOLADA seq=19 id=op-ensayo-reinicio-000019` | correcto |
| 2 | 19 | 19 | 0 | paso 19 (≥ 19 esperado) | cierre forzado (am force-stop) | 18 (seq 20…37) | `ENCOLADA seq=37 id=op-ensayo-reinicio-000037` | correcto |
| 3 | 18 | 37 | 0 | paso 37 (≥ 37 esperado) | cierre forzado (am force-stop) | 17 (seq 38…54) | `ENCOLADA seq=54 id=op-ensayo-reinicio-000054` | correcto |
| 4 | 17 | 54 | 0 | paso 54 (≥ 54 esperado) | solo verificación | — | — | correcto |

## Comprobaciones en cada arranque

1. Toda operación acusada (`ENCOLADA`) antes del cierre aparece después: nada perdido.
2. Las `seq` encontradas son exactamente 1..m, sin huecos ni repetidas, y `pendingCount` coincide: nada duplicado ni a medias.
3. Ninguna fila inválida: cada payload se lee y cuadra con su suma de verificación.
4. El borrador existe y su paso es ≥ el último `BORRADOR_GUARDADO` acusado.
5. El almacén abrió con la misma clave del almacén seguro (sin `ERROR`).

## Registros

- Arranque 1: `ensayo-reinicio-20261119-141025-arranque-1.log`
- Arranque 2: `ensayo-reinicio-20261119-141025-arranque-2.log`
- Arranque 3: `ensayo-reinicio-20261119-141025-arranque-3.log`
- Arranque 4: `ensayo-reinicio-20261119-141025-arranque-4.log`

## Veredicto

PASÓ: ninguna operación acusada se perdió, duplicó ni quedó a medias, y el borrador sobrevivió a cada cierre.

La herramienta de ensayo se desinstaló al terminar: sí.
