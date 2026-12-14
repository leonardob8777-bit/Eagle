# Protección de la limpieza nativa heredada del kernelcache

`clearkerncachedata()` sigue declarado en `offsets.h` y compilado desde
`offsets.m`, aunque no tiene llamadores directos en los fuentes actuales.
El binario Release `arm64e` generado en esta rama eliminó ese símbolo por
`dead stripping`; no se comprobó una invocación dinámica en una build de
usuario. La declaración se conserva para no cambiar la interfaz fuente.
Antes borraba tanto `kernelcache` como `kernelcache.eagle-previous` por nombre.
Esto contradecía la protección de la copia de recuperación en Laboratorio.
La función conserva su nombre y la limpieza habitual cuando no hay backup,
pero ahora se detiene antes de borrar el activo o las preferencias si `lstat`
encuentra el nombre del backup o no puede inspeccionarlo con certeza.

`verify_kernelcache_preference_cleanup.py` compila las funciones nativas
reales con rutas y preferencias aisladas. Comprobó que un backup normal y un
enlace simbólico permanecen intactos, que también permanece el activo y que
las preferencias no se borran. Sin backup, el activo y las preferencias se
limpian como antes. Un directorio padre que produce `ENOTDIR` detiene la
limpieza. Pasaron además `verify_eagle_native_names.py`, los fixtures de
publicación e importación, y una compilación Release `arm64e` sin firma.

El guard solo protege este punto de entrada heredado. No lo coordina con la
reserva Swift de kernelcache, y `lstat` seguido de `unlink` no es atómico. No
se probó el efecto físico en iPhone ni la reversión del vnode.
