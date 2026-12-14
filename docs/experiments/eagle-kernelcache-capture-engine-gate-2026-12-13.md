# Captura de kernelcache: contrato pendiente del motor

Rama aislada: `experiment/eagle-kcache-engine-capture`, basada en la integración
`e36002de`. La revisión conserva `fetchkcache()` y la ruta DarkSword que usa la
comunidad. No registra otro motor ni amplía versiones admitidas.

## Corrección acotada de búsqueda

En `pe/vnode.m`, `vn_childvnode` devuelve `UINT64_MAX` cuando no encuentra el
archivo. La ruta de origen de `vn_fileredirect` comprobaba solo cero después
del fallback: podía leer `v_data` y escribir usando esa dirección inválida.
`vnodebyopen` también puede producir cero cuando falla una lectura nativa.
Ahora ambas rutas rechazan cero y `UINT64_MAX` para vnode directo, directorio
y resultado del hijo antes de leer o escribir el kernel. Los argumentos nulos
se rechazan y los outputs se ponen a cero antes de buscar. El caso válido
conserva sus lecturas, escritura y outputs anteriores.

`verify_kernelcache_vnode_lookup.py` ejecuta el cuerpo nativo real de
`vn_fileredirect` en un fixture Objective-C: origen/destino directos,
fallback válido, ambos sentinelas en cada fase y argumentos nulos. Los casos
rechazados no llegan a las lecturas o la escritura simuladas. También pasaron
los verificadores de publicación del kernelcache, exclusión de operaciones,
límite de dependencias nativas y nombres nativos. Esto no prueba una
redirección física ni la restauración de un vnode.

## Por qué aún no existe una captura independiente

`fetchkcache.swift` consulta `ds_is_ready` y las direcciones `ds_get_our_proc`
y `ds_get_our_task`, y llama a `vn_fileredirect`/`vn_fileunredirect` fuera del
adaptador seleccionado. Mover solo esas consultas a `EaglePrepareEngine`
dejaría al capturador usando el vnode y el estado global de DarkSword. Una
implementación alternativa podría anunciar Prepare listo pero escribir sobre
el motor anterior.

La ruta nativa tampoco ofrece un recibo de restauración auténtico:
`vn_fileredirect` lee `v_data` con `ds_kread64` sin distinguir cero de error,
llama a `ds_kwrite64` sin resultado y devuelve `true`. `vn_fileunredirect`
llama a la misma escritura sin resultado y **siempre devuelve `true`**.
`fetchkcache` ignora ese valor en un `defer` después de publicar el archivo;
por eso puede informar captura correcta aunque el vnode siga redirigido.
Un `Bool` adicional en Swift no solucionaría ese falso éxito.

La publicación mueve primero un cache activo a `.eagle-previous`. Si falla la
redirección, la apertura o la copia, conserva ese backup fuera del pathname
activo. Es intencional: `offsets.m` advierte que puede abrir el pathname antes
de validar la identidad de modelo/build. Restaurar automáticamente cualquier
backup podría reactivar bytes de otra build. El archivo previo sigue
recuperable; para una restauración automática harían falta identidad de
runtime, inode/tipo del backup, validación exacta del contenido y `rename`
exclusivo con lectura posterior. Un archivo activo creado por otro proceso
no debe sobrescribirse.

En el camino de éxito, `fetchkcache` descarta el backup en cuanto publica un
archivo con magic IMG4. Los tres llamadores hacen `dlkcache()` **después**;
si falla la resolución de offsets, ya se perdió el backup anterior. El
importador manual sí vincula publicación y `validatePublished` en una
transacción; la captura necesita un recibo equivalente que abarque copia y
resolución antes de descartar el backup.

## Puerta de implementación

1. Añadir a la primitiva nativa una lectura y escritura comparada de 64 bits
   con lectura posterior, distinguiendo fallo limpio de mutación incierta.
   Conservar la advertencia de que el transporte DarkSword reescribe bloques
   de 32 bytes y no es atómico frente a cambios del kernel.
2. Crear un recibo de redirect con identidad estable de ambos vnodes,
   `v_data` original y aplicado, offsets y motor propietario. Verificar cada
   lectura, la aplicación y la restauración antes de descargarlo. Ante estado
   incierto, bloquear nuevas capturas/Prepare y conservar un diagnóstico;
   no publicar ni reportar éxito.
3. Hacer que el motor seleccionado posea la apertura y cierre de la fuente
   redirigida durante toda la operación, bajo una reserva que impida cambiar
   de motor o reejecutar Prepare a mitad de copia. La publicación local
   puede seguir siendo compartida, pero solo después de confirmar el cierre
   nativo. El backend nuevo debe implementar su propio redirect y cleanup;
   no puede llamar al vnode de DarkSword por defecto.
4. Unir la captura y `dlkcache()` bajo un recibo de publicación: conservar el
   backup hasta que el cache nuevo produzca offsets válidos para la identidad
   actual, y recuperar únicamente el archivo previo cuya identidad y bytes
   puedan verificarse. Un resultado inconcluso conserva ambos archivos sin
   presentar offsets listos.
5. Probar con fallos de lectura/escritura antes y después de mutar, cambios
   de identidad, timeout, apertura fallida, copia parcial, publicación y
   restauración repetida. Repetir en iPhone con modelo/build exactos y leer
   el vnode antes y después. Un fixture y un build `arm64e` no demuestran
   la seguridad física de esta mutación.

**Estado:** se corrigió solamente la aceptación de vnodes nulos o `-1`.
`fetchkcache` sigue usando DarkSword y el valor de retorno de unredirect no
es una prueba de restauración. No se hizo IPA ni se ejecutó Prepare o una
captura en un dispositivo con esta rama.
