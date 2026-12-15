# Limpieza de borradores de fondos por identidad y descriptores

## Riesgo reproducido

`EagleWallpaperBuildDrafts.pruneOrphans` comprobaba con `lstat` un directorio
temporal de una sesión anterior y después llamaba a `FileManager.removeItem`
sobre su nombre. Un segundo escritor con acceso al mismo contenedor podía
sustituir ese nombre entre ambas operaciones. El fixture de este corte
reproduce en `e33a3f5d` que se borraba recursivamente el directorio sustituto
y quedaba vivo el borrador original. No se ha demostrado que otra app sin
acceso al contenedor pueda provocar la carrera.

El mismo patrón de borrado por nombre estaba en los dos `catch` del builder y
en la limpieza posterior a la instalación desde Fondos y Estilos Completos.

## Cambio

- Cada build crea la raíz con `mkdirat` bajo el directorio temporal abierto;
  fija `dev/inode` con `openat` y verifica el nombre antes de crear el
  descriptor. `BuildResult` conserva esa identidad para la limpieza posterior.
- La poda enumera el temporal mediante FD y procesa a lo sumo 4096 entradas y
  ocho borradores por llamada. Preserva la sesión actual y la fuente elegida.
- Un borrador candidato pasa a un nombre privado con `RENAME_EXCL`. Se
  comprueba la identidad después del movimiento y antes de abrirlo. La
  limpieza recorre únicamente descriptores de directorio con `openat`,
  `fstatat` y `unlinkat`, con un máximo de 1024 entradas y profundidad 16.
  Solo acepta la estructura y los nombres que escribe el builder, hasta 300
  fotogramas JPEG. Rechaza enlaces, archivos especiales, hardlinks y
  componentes desconocidos.
- Si la identidad cambió, no se desciende ni se borra el sustituto. Una
  reversión de la cuarentena usa `RENAME_EXCL` y solo devuelve el inode
  original; si el nombre está ocupado, el borrador se conserva en cuarentena.
  Los `catch` y los dos consumidores de `BuildResult` usan esta misma limpieza.

## Comprobación y límites

`verify_wallpaper_draft_cleanup.py` reproduce el fallo anterior y verifica el
flujo nuevo con un borrador de 300 fotogramas, fuente seleccionada, sesión
actual, enlace, sustitución antes y después de la cuarentena, limpieza
repetida, fallo parcial y directorio temporal concurrido. La prueba del
installer cubre admisión, cancelación, reintento y limpieza.
`verify_wallpaper_builder.py` terminó con código cero en simulador y comprobó
imagen fija, profundidad, video, cancelación y limpieza final. La compilación
del builder con comprobaciones estrictas también pasó por separado.

La limpieza es conservadora y no transaccional: un archivo inesperado en una
rama posterior puede dejar un borrador parcialmente limpiado, que no se
publica ni se instala. Un cambio del formato interno del builder debe ir
acompañado de la actualización de la lista de nombres permitidos. Un escritor
adversarial dentro del mismo contenedor todavía puede competir entre
`mkdirat` y la primera apertura, sustituir la raíz después de cerrar el FD
antes de las escrituras del builder por pathname, o competir por un nombre de
cuarentena aleatorio. Este corte protege el borrado, no fija toda la
construcción por FD ni constituye un bloqueo entre procesos. Los restos por
encima de los límites pueden quedar sin alcanzar por la poda, incluso en
llamadas repetidas si hay más de 4096 entradas anteriores en el orden de
`readdir`; requerirán una limpieza futura o la purga del temporal por iOS.
No se verificó ningún efecto físico en iPhone ni se generó IPA en este corte.
