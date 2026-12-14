# Límite de tamaño durante la captura de kernelcache

Rama aislada `experiment/eagle-kcache-capture-byte-cap`, basada en la
integración `9f2ff706`. La importación manual ya rechazaba fuentes de más de
1 GiB; la captura automática copiaba la fuente redirigida hasta EOF sin el
mismo límite. `EagleKernelCachePublication.copyCapture` aplica ahora 1 GiB
durante esa copia y distingue lectura fallida, escritura fallida y exceso de
tamaño. La copia y la validación de staging terminan **antes** de aparcar el
cache activo mediante el `beforePublish` existente. Si la fuente supera el
límite o falla la copia, el publicador retira su staging y deja el cache
activo en su ruta. No cambia la importación manual ni el redirect nativo.

`verify_kernelcache_capture_limit.py` ejecuta el helper y el publicador reales
con archivos pequeños y un límite inyectado. Comprueba el tamaño exacto,
exceso antes de publicar, lectura detenida antes de consumir toda la fuente,
activo intacto sin crear backup en el exceso, park único en éxito, ausencia de
staging y errores de lectura/escritura. Pasaron
además los verificadores de publicación,
importación, exclusión de operaciones y nombres nativos. Una copia de una
fuente excesiva puede ocupar como máximo el límite de staging antes de ser
rechazada; esta prueba no ejecuta un kernelcache real.

Este corte **no valida la captura automática completa**. Si el park se inicia
y falla con resultado incierto o la publicación falla después de aparcar,
el activo aún puede quedar ausente con un backup recuperable. El `Bool` de park
sigue ocultando ese estado, el backup puede descartarse antes de XPF y
los dos vnodes del redirect no están retenidos ni restaurados con lectura
posterior. Los candidatos previos para esas transacciones permanecen aislados
por carreras y por la ausencia de una operación de retención/liberación de
vnode verificada para cada build. No habilitar versiones ni efectos nuevos a
partir de este límite de almacenamiento.
