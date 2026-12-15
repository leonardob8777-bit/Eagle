# Kernelcache: laboratorio de cortes del diario

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-kcache-journal-gate-2026-12-14`, basada en `5289ce42`.
Continúa el [diseño del diario](eagle-kernelcache-restart-journal-design-2026-12-14.md)
y la [auditoría de instantánea FD/XPF](eagle-xpf-journal-path-audit-2026-12-14.md).
No modifica Prepare, XPF, offsets, vnode, los datos del usuario ni la app.

## Protocolo representado

`scripts/fixtures/eagle_kcache_restart_journal_candidate.py` modela un diario
versionado de hasta 4096 bytes en un directorio privado. Abre directorio,
activo, backup y diario con descriptores, `O_NOFOLLOW`, tipo regular,
`st_nlink == 1` e identidad `dev+ino`. Comprueba modelo/build. Rechaza un
backup anterior antes de iniciar una captura nueva. Para cada publicación
escribe `journal.tmp` con `O_EXCL`, sincroniza su descriptor, comprueba tipo,
tamaño e identidad del staging, renombra dentro del mismo directorio y
sincroniza el directorio. La transición `pending`→`validated` conserva
operación, modelo, build e identidad original. Un staging abandonado o un
registro parcial queda como recuperación, no se borra por nombre.

La fase `pending` se publica antes de aparcar el activo. El fixture aparca A,
publica B y usa un **parser simulado** que abre un descriptor de B. La fase
`validated` contiene la identidad de ese descriptor y solo se propone cuando
coincide con el activo. Un backup validado puede permanecer si falla su
eliminación. Una limpieza explícita borra solo el backup cuya identidad
coincide con el recibo y después retira el diario. La clasificación
`validated-candidate` **no autoriza iniciar XPF en Eagle**.
La limpieza recibe modelo/build de runtime por separado: no toma la identidad
de sistema del propio diario como autoridad para eliminar archivos.

## Cortes y resultados observados en macOS

`python3 scripts/lab_kcache_restart_journal.py` lanza un proceso nuevo por
corte y lo termina con `os._exit`. Otro proceso vuelve a abrir los archivos y
comprueba su estado. Pasaron diez cortes:

| Corte | Estado al reabrir | Archivos conservados |
| --- | --- | --- |
| Antes del diario | Preflight normal pendiente | Activo A |
| Staging del diario o `pending` publicado | Recuperación | Activo A |
| Después de aparcar | Recuperación | Backup A |
| Después de publicar o simular el parser | Recuperación | Activo B y backup A |
| Staging de `validated` | Recuperación | Activo B y backup A |
| `validated` publicado | Candidato validado, requiere pruebas externas | Activo B y backup A |
| Backup retirado, diario presente | Candidato validado, requiere pruebas externas | Activo B |
| Diario retirado | Preflight normal pendiente | Activo B |

También pasaron: backup legado sin diario, cambio de modelo/build, sustitución
de activo o backup, enlaces simbólicos/duros, FIFO, diario truncado o mayor del
límite y cambio del nombre del directorio después de abrirlo. En esos casos
el laboratorio conserva los objetos desconocidos. Una sustitución A→B→A del
pathname se rechaza cuando el descriptor que abrió el parser simulado tiene
otro inode, aunque las comprobaciones anterior y posterior vean A.

## Brechas que impiden promoción

El fixture modifica B **en el mismo inode** tras `validated`: la clasificación
por `dev+ino` todavía da `validated-candidate`. Esta prueba expone la brecha,
no un éxito. Se necesita una instantánea privada CoW creada desde FD, probar
qué FD abrió el XPF real y contrastar la imagen con el kernel de la build.
El [probe de clonación para dispositivo](eagle-xpf-journal-path-audit-2026-12-14.md)
compila para arm64e pero no se ejecutó en iPhone. El parser de este laboratorio
no es XPF; tampoco ejecuta la ruta de arranque de Eagle ni mide una imagen de
hasta 1 GiB.

`os._exit` simula cierre de proceso, no pérdida de energía. Los retornos de
`fsync` en este Mac no prueban durabilidad APFS en iPhone. Un proceso no
cooperativo con acceso al directorio podría sustituir un nombre entre la
comprobación y `rename`/`unlink`; el modelo presupone una reserva única y
directorio privado. Un diario `validated` escrito por un actor externo tampoco
es una prueba auténtica de análisis. La migración real de backups anteriores
debe conservar el acceso de usuarios con un backup válido, sin atribuirlo a
una operación que no tiene recibo. Aún faltan retención verificable de ambos
vnodes, rollback y lectura posterior de `v_data`.

Por esas razones esta rama deja el diario en `scripts/fixtures`. No crea una
puerta de arranque, no altera las preferencias, no genera IPA y no presenta la
compatibilidad iOS 26 como demostrada.

Una [extensión posterior del laboratorio](eagle-kcache-journal-content-digest-2026-12-14.md)
añade huellas de contenido al registro experimental y convierte la mutación
persistente dentro del mismo inode en `recovery`. Conserva explícita la carrera
del pathname que vuelve a abrir XPF.
