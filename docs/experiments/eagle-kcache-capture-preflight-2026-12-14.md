# Preflight de rutas antes de redirigir el vnode

Rama aislada `experiment/eagle-kcache-capture-preflight-2026-12-14`, creada
desde `c50fec06` de `integration/eagle-stability-2026-12-13`.

La captura automática antes ejecutaba `vn_fileredirect`, abría la fuente y
podía copiar hasta 1 GiB a staging aunque el destino ya tuviera un respaldo
`.eagle-previous` varado, un respaldo ocupado o un archivo no admisible. En
esos casos `parkExistingForCapture` rechazaba al final, pero la redirección
nativa y la copia ya habían ocurrido.

`preflightCapturePaths` comprueba con `lstat` que el destino está ausente o es
un archivo regular/symlink y que el respaldo está ausente. Es de solo lectura.
El adaptador DarkSword la invoca antes de `vn_fileredirect`; la comprobación
existente justo antes de publicar permanece y decide con el estado actual.
Por tanto, una carrera después del preflight sigue fallando cerrada en la
puerta de publicación. La importación manual no usa este preflight y mantiene
su flujo anterior.

`verify_kernelcache_publication.py` ejecuta el helper Swift real con archivos
temporales. Comprueba destinos ausentes y regulares, symlink activo, directorio,
respaldo regular o symlink, y respaldo ocupado cuando el activo existe.
También exige que el preflight no altere los bytes y que aparezca antes de
`vn_fileredirect` en el adaptador. Pasaron además importación manual, límite
de captura, exclusión de operaciones, capacidad del motor y nombres nativos.

Este cambio evita una redirección y una copia innecesarias en estados ya
bloqueados. No restaura un vnode, no cierra la carrera de nombres ni conserva
el backup hasta validar XPF. El candidato anterior
`experiment/eagle-kcache-backup-after-xpf` aparca el activo antes del redirect
y no se integra aquí. Ningún efecto de captura o Restore se probó en iPhone;
no se modificaron matrices de compatibilidad ni se creó IPA.

La transacción nativa sigue bloqueada por evidencia concreta en `pe/vnode.m`:
`vnodebyopen()` cierra el FD antes de devolver el puntero de vnode;
`vn_fileredirect()` escribe `v_data` sin lectura posterior comprobada y
`vn_fileunredirect()` devuelve éxito sin comprobar su escritura. Sin retener
ambos vnodes con una referencia verificable y sin recibo de restauración, un
rollback automático de archivos no puede afirmar que el redirect nativo se
revirtió. El preflight no altera estas funciones.
