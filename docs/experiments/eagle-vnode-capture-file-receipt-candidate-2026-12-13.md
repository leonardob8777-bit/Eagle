# Recibo experimental de archivos para capturar kernelcache

Rama aislada: `experiment/eagle-vnode-transaction-candidate`, basada en
`integration/eagle-stability-2026-12-13` (`8f5ccccf`). No cambia el redirect
activo ni los tres llamadores de `fetchkcache()`.

## Pieza implementada

`EagleKernelCachePublication.captureValidated()` prepara el lado de archivos
de una futura captura nativa. Aparca el cache anterior, recibe bytes sólo
cuando el backend informa que restauró y comprobó el vnode, valida el staging
antes de publicarlo, ejecuta XPF mediante un callback y conserva el backup
hasta que éste termina. Si XPF falla, revierte sólo el archivo publicado cuya
identidad de dispositivo e inode coincide con el recibo. Un reemplazo
concurrente se conserva y se informa como `recoveryFailed`. Un estado nativo
incierto impide publicar y se informa por separado de un rechazo limpio.

El fixture `verify_kernelcache_capture_candidate.py` compila el helper real en
Swift 5 y 6, y usa archivos temporales del sistema. Inyecta rechazo antes de escribir,
estado incierto tras escribir, magic inválido, fallo y éxito de XPF, un
publicador concurrente y reemplazos del archivo durante XPF. Comprueba que
el backup sigue disponible y que no quedan archivos de staging. Pasaron
también `verify_kernelcache_import.py`, `verify_kernelcache_publication.py` y
`verify_kernelcache_operation_gate.py` con el helper extendido.

## Por qué no se conectó al motor

La devolución `.restored(bytes:)` es un contrato que debe cumplir el backend
nativo; este helper no puede comprobar un vnode. Hoy `vnodebyopen()` cierra el
descriptor antes de devolver el puntero y el fallback `vn_childvnode()`
recorre namecache sin retenerlo. La búsqueda del árbol no encontró una
operación `vnode_get`, `vnode_ref`, `vnode_put` ni una primitiva de llamada a
funciones del kernel. Mantener abierto únicamente el descriptor del archivo
destino no retiene el vnode de origen cuando esa ruta exige el fallback.

Además, `vn_fileredirect()` escribe `v_data` sin comprobar resultado y
`vn_fileunredirect()` siempre devuelve éxito. Un `Bool` del writer comparado
de 64 bits tampoco distingue una escritura que pudo ocurrir aunque la lectura
posterior fallara. Conectar `captureValidated()` a ese redirect permitiría a
un callback afirmar restauración sin prueba y sería inseguro. El helper no
impone todavía una cuarentena persistente después de `uncertainKernelState`;
debe hacerlo el futuro dueño de la sesión antes de ofrecer reintentos.

## Puerta de integración

1. Obtener referencias estables de **ambos** vnodes desde el backend elegido
   y conservarlas hasta terminar la lectura posterior de restauración. Una
   alternativa basada sólo en descriptores debe demostrar que puede abrir
   también el origen en cada build admitida; de lo contrario reduciría la
   compatibilidad actual.
2. Sustituir el `Bool` nativo por un recibo de tres estados con identidad de
   boot, build, backend, vnodes y valores original/aplicado. Si la escritura o
   su lectura posterior son inciertas, conservar referencias, recibo y
   cuarentena en vez de repetir la operación.
3. Enlazar esa restauración comprobada con `captureValidated()`, ejecutar XPF
   antes de borrar el backup y actualizar los tres llamadores para consumir
   `applied`, `appliedWithBackup`, `rejectedCleanly`, `uncertainKernelState` y
`recoveryFailed` por separado.
4. Probar fallos inyectados del cuerpo nativo y luego en dispositivo con la
   build exacta. Los fixtures de archivos y la compilación no acreditan la
   vida de vnodes ni una captura real.

**Estado:** candidato sin llamadores de producción. La compilación Debug iOS
sin firma terminó con salida cero y produjo un ejecutable Mach-O `arm64e`.
Pasaron el fixture nuevo en Swift 5/6 y los tres verificadores existentes
citados arriba. No se generó IPA ni se ejecutó una captura física.
