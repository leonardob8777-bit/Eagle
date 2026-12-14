# Salida de App Decrypt: tipo y enlace antes de truncar

Rama `experiment/eagle-decrypt-file-safety`, derivada de la integración
`cf85a13f`. El cambio se limita al escritor `write_file` de
`EagleSources/kexploit/decrypt.m` y a su fixture.

La apertura anterior usaba `O_TRUNC`: al seguir un enlace simbólico podía
truncar otro archivo antes de comprobar el destino. Ahora abre sin truncar,
con `O_NOFOLLOW`, `O_CLOEXEC` y `O_NONBLOCK`. Este último evita bloquearse al
abrir una FIFO sin lector. Con el descriptor abierto, `fstat` exige archivo
regular y exactamente un enlace. Solo entonces se ejecuta `ftruncate(0)` y
el bucle de escritura. Se conserva `O_CREAT`, el modo `0644` sujeto al `umask`
para archivos nuevos y el modo de un archivo existente. No se añadió un
límite arbitrario de tamaño; las escrituras se acotan a `SSIZE_MAX` por llamada.
El [manual de Apple para `open(2)`](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/open.2.html)
documenta las propiedades de `O_TRUNC`, `O_NOFOLLOW`, `O_NONBLOCK` y el modo
afectado por `umask`.

Tras escribir, `fsync` y `close` deben terminar correctamente antes de
informar éxito. Un fallo de apertura, `fstat`, truncado, escritura, sync o
cierre devuelve error. Como antes, un fallo después de truncar puede dejar la
salida parcial; el llamador recibe error y no debe presentarla como binario
válido. Una publicación atómica con archivo temporal y rename requeriría un
contrato de reemplazo distinto y no forma parte de este cambio mínimo.

`scripts/verify_app_decrypt_write_file.py` compila y ejecuta la función real
extraída de `decrypt.m`. Comprobó creación, reemplazo y conservación del modo
ejecutable `0755` de un binario existente,
salida vacía, rechazo de symlink, hardlink y FIFO, además de fallos inyectados
en `fstat`, `ftruncate`, `write`, `fsync` y `close`. También comprobó reintento
de `EINTR` y escritura parcial. Pasó en macOS normal y con ASan/UBSan, y la
sintaxis del fixture pasó para `arm64e-apple-ios16.0`. Un enlace simbólico en
un directorio **padre**, un hardlink añadido tras `fstat`, o un reemplazo
concurrente de la ruta después de abrir, necesita anclaje de directorio y
publicación transaccional si el origen de `outputPath` deja de ser confiable.
La prueba no ejecuta DarkSword ni un iPhone.
