# Island: conservar un destino de caché ocupado

La ruta de publicación de `EagleIslandGalleryPackage.prepareVerified` comprobaba
si existía `singularity-live-v1`, lo movía a una copia `.previous-*` y, tras
publicar 17 frames nuevos, borraba recursivamente esa copia. La ruta corría
cuando el destino no pasaba la validación del manifiesto. Una reproducción
temporal con `FileManager` confirmó que un archivo o directorio ajeno perdía
su contenido tras una descarga válida; un enlace simbólico perdía el enlace,
aunque su destino externo sobrevivía. El caso anterior `recover-occupied`
solo probaba una descarga fallida antes de esa publicación.

Ahora la transacción detecta también enlaces rotos con `lstat`. Si el destino
está ocupado, mueve el objeto a `.preserved-<id>-v<version>-<UUID>` y no lo
borra después de publicar el paquete verificado. El rollback de publicación
o escritura del manifiesto usa esa misma copia y verifica `dev`, `inode` y
tipo antes de moverla. Si la identidad cambia, Eagle detiene el flujo y no
mueve el sustituto. Si el cambio ocurre después de publicar los frames pero
antes de restaurar por un fallo del manifiesto, puede quedar la caché nueva
en el destino; el executor recibe error y no inicia Apply. La transacción se
serializa dentro del proceso; si otro intento ya publicó los mismos frames,
el segundo los reutiliza. Una cancelación se comprueba antes del primer
movimiento.

La preparación cuenta copias `.preserved-*` y copias legacy `.previous-*`
del mismo tema mediante un descriptor del directorio. Solo cuenta nombres
con UUID válido. Si ya hay ocho copias, o la enumeración excede 4096 entradas,
falla antes de mover el ocupante. No borra copias automáticamente para liberar
el cupo. El error se muestra mediante el mensaje ya localizado de que la
descarga o verificación no se completó y que la apariencia aplicada no cambió.

La prueba de paquete compara el código público anterior con el nuevo: reproduce
la pérdida anterior de archivo y directorio, y comprueba la retención de
archivo, directorio y enlaces válidos/rotos, el cupo con copias antiguas,
sustitución de inode antes y después de publicar, reuso de una caché válida
publicada durante la descarga, rollback de publicación/manifiesto y
cancelación. Pasaron 11 estados de ocupación y reutilización tardía, 70
escenarios de paridad y nueve de recuperación selectiva. También pasaron los
verificadores de lectura de backup, identidad en lectura y flujo de acciones
Island (640 escenarios); el simulador temporal se eliminó al terminar.
La compilación Release sin firma para iOS produjo un ejecutable arm64e.

Límites: el cupo es por cantidad de objetos, no por bytes. Los retenidos están
en Caches y iOS puede purgarlos. Una escritura desde otro proceso con acceso al
mismo contenedor aún puede competir entre `lstat`, `FileManager.moveItem` y el
rollback; la verificación reduce el riesgo, pero no ofrece atomicidad entre
procesos. Si el cupo se llena, Eagle conserva los archivos y esa aplicación
queda pendiente de revisar la caché. No se cambian las puertas de iOS 26 ni el
motor nativo; las pruebas de simulador no demuestran Apply o Restore físico.
