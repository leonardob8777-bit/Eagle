# Huella de contenido del diario de kernelcache: laboratorio

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-kcache-xpf-byte-identity-2026-12-14`, desde `d7c8a97f`.
Este cambio solo modifica el fixture del diario y su prueba. No enlaza el
diario con Eagle, Prepare, XPF ni el arranque.

## Brecha reproducida y cambio del modelo

El [laboratorio anterior](eagle-kcache-restart-journal-crash-lab-2026-12-14.md)
reabría un registro `validated` y comparaba `dev+ino` del activo y del backup.
Su prueba escribía `C` encima de `B` en el mismo inode después de validar, y
la clasificación seguía dando `validated-candidate`. Eso podía atribuir bytes
distintos al mismo intento. La identidad del archivo tampoco protegía un
backup modificado en el mismo inode antes de la limpieza.

El registro experimental usa ahora esquema 2. En `pending` guarda SHA-256 del
activo original leído por FD acotado. El parser simulado lee `B` por FD y
guarda su huella en `validated`. Al reabrir, el modelo lee en bloques de hasta
1 MiB, con tamaño total máximo de 1 GiB, verifica tipo regular, un solo
enlace, `dev+ino`, tamaño y marcas de modificación antes/después, y compara
las huellas. Si el activo o el backup cambiaron de manera persistente, devuelve
`recovery` y conserva el backup. El cambio de esquema rechaza registros
anteriores del propio laboratorio; no existe un diario productivo que migrar.

`python3 -B scripts/lab_kcache_restart_journal.py` pasó los diez cortes de
proceso y las pruebas de enlaces, sustituciones, modelo/build y directorio.
El caso de modificación *in place* de `active` que antes era un candidato
validado ahora da `recovery`. Otro caso modifica `backup` en el mismo inode y
comprueba que la limpieza no lo elimina.

## Límite deliberadamente visible

La prueba `opaque-xpf-window` clasifica `B` como candidato, aparca su nombre,
coloca `C`, hace que un parser por pathname lea `C`, restaura el nombre de `B`
y vuelve a clasificar. Ambas huellas y los inodes antes/después coinciden, a
pesar de que el parser abrió `C`. El binario XPF incluido vuelve a abrir un
pathname y no ofrece un resultado con el FD o hash realmente procesado. Por
ello una huella del diario **no autoriza** confiar en sus offsets ni conectar
esta implementación a Prepare.

La [instantánea desde FD](eagle-xpf-fd-snapshot-lab-2026-12-14.md) prueba por
separado `fclonefileat` y copy-on-write en macOS. Todavía no se pasa esa
instantánea al XPF real, no se probó en un iPhone y no se demostró que la
imagen corresponda al kernel de modelo/build: SHA-256 detecta un cambio de
bytes, pero no autentica esa correspondencia ni garantiza que XPF lea los
bytes del digest. Hashes de hasta 1 GiB para
activo y backup añaden lectura, tiempo y batería; el modelo no mide esos
costes. `os._exit` y `fsync` en Mac tampoco prueban durabilidad ante pérdida
de energía en iPhone. La limpieza por nombre conserva una carrera frente a
un escritor no cooperativo con acceso al directorio privado.

La puerta siguiente exige que XPF consuma la instantánea privada creada desde
el FD validado, que se pueda comprobar la identidad de los bytes que analizó,
que el diario sobreviva cortes en iPhone y que la retención/restauración de
ambos vnodes tenga un recibo por build. Este laboratorio no cambia admisión de
iOS, efectos ni preferencias; no genera IPA.
