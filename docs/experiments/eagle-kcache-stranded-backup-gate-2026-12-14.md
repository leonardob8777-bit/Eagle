# Respaldo previo sin kernelcache activo

Rama aislada `experiment/eagle-kcache-stale-backup-guard`, basada en
`integration/eagle-stability-2026-12-13` (`e00e3e2b`).

La captura automática usa `parkExisting(at:)` antes de publicar y después
llama a `discardBackup()`. Antes de este cambio, `parkExisting(at:)` devolvía
éxito si no existía `kernelcache`, sin mirar `.eagle-previous`. Si quedaba un
respaldo de un intento anterior y faltaba el archivo activo, la nueva captura
podía publicar y borrar ese respaldo, aunque no lo hubiera creado.

Ahora el helper rechaza ese estado. Comprueba el nombre de respaldo con
`lstat`, de modo que también detecta un enlace simbólico roto. Si no hay
activo ni respaldo, la ruta de publicación previa sigue habilitada. Si hay
activo, el park exclusivo conserva la conducta anterior. La importación
manual usa otro método que ya informa `appliedWithBackup` y conserva el
respaldo previo; no se modifica.

`verify_kernelcache_publication.py` compila el helper real y prueba en un
directorio temporal un respaldo regular y otro simbólico sin archivo activo.
Inyecta la llamada `parkExisting` en `beforePublish`, comprueba el rechazo,
los bytes del respaldo, la ausencia de un activo nuevo y la limpieza de
staging. Pasaron también los verificadores de importación manual, límite de
captura, exclusión y capacidad del motor. No hubo build ni prueba física.

Este guard sólo cubre un respaldo que ya estaba presente al comprobarlo.
Una sustitución concurrente de nombres entre `lstat` y la publicación o
`discardBackup` sigue sin recibo de identidad atómico. Tampoco cambia que el
respaldo de una captura normal se descarte antes de XPF, ni demuestra la
restauración del vnode. Para resolver esos problemas sigue pendiente un
recibo nativo y de archivos que abarque captura, cierre, publicación, XPF y
recuperación; los candidatos existentes no cumplen esa puerta.
