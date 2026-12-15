# Límites de ZIP para Passcode en Estilos completos

`CompletePasscodeStyleEngine.images(from:)` aceptaba hasta 50 MiB comprimidos
desde el descargador, pero construía el lector ZIP sin límite de entradas y
extraía cada imagen que coincidiera con un dígito sin límite previo por imagen.
Un tema con muchas entradas o expansión grande podía consumir memoria y CPU
antes de llegar a los diez dígitos. La ruta de escritura leía después como
máximo 8 MiB por número, por lo que una imagen mayor podía escribir primero y
fallar durante la verificación.

La nueva prevalidación limita el paquete a 50 MiB comprimidos, 4.096 entradas
ZIP, 128 MiB declarados al expandir y 8 MiB por imagen candidata. La ruta
Apply rechaza también cualquier imagen de más de 8 MiB antes de escribirla.
El rechazo usa un mensaje localizado en inglés, español, chino, ruso y
vietnamita; un ZIP malformado por otra causa conserva su error anterior.

Se inspeccionaron 88 paquetes `.passthm` locales: los 88 eran ZIP legibles,
con un máximo de 10 entradas, 204.523 bytes por imagen y 1.873.798 bytes
expandidos por paquete. Esta muestra incluye posibles copias y no representa
todos los paquetes futuros de la comunidad. Los límites dejan margen frente
a lo observado, pero un paquete futuro que los supere se rechazará.

`verify_complete_style_passcode_zip_bounds.py` ejecuta el método real extraído
con ZIP válidos de 10 dígitos, 4.096 y 4.097 entradas, una imagen mayor de
8 MiB y expansión mayor de 128 MiB. `verify_passcode_transaction.py
oversize-image` comprueba que Apply no escribe un número demasiado grande.
Son pruebas de host y no verifican el teclado de bloqueo de un iPhone.
