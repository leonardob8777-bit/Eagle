# Reservar la pila antes del hilo PAC

Rama aislada `experiment/eagle-pac-preallocate-stack`, desde la integración
`748e9a34`. No incluye el candidato separado de lectura del gadget ni cambia
la admisión de Prepare, las matrices, la firma PC/LR o las llamadas a
SpringBoard.

`remotepac()` creaba primero el hilo Mach y después reservaba su pila local de
16 KiB. Si `malloc` fallaba, llamaba a `paccleanup()` para terminar un hilo
que aún no se había reanudado, pero `paccleanup()` no verifica que la
terminación haya concluido antes de continuar. El cambio reserva y prepara la
pila antes de crear el hilo. Si falla la memoria, no existe un hilo que limpiar;
si falla `thread_create`, se libera la pila. La ruta de éxito sigue usando la
misma pila, estado, puerto de excepción y limpieza.

`verify_pac_helper_allocation.py` compila y ejecuta los cuerpos reales de
`remotepac()` y `paccleanup()` con operaciones Mach inyectadas. Comprueba el
orden de reserva y creación, fallo de memoria sin hilo, fallo de creación con
una liberación de pila, ausencia de puerto/estado en ambos casos, y paridad de
la ruta de éxito y del resultado inválido. También compila el mismo fixture
para la sintaxis `arm64e-apple-ios16.0`. El cambio no toca el contrato de
`thread_create` cuando una llamada fallida devuelve un handle parcial, ni
resuelve la terminación del hilo tras `thread_resume`, la respuesta Mach o las
obligaciones de los ocho llamadores PAC. Hace falta prueba en dispositivo antes
de atribuirle un efecto de estabilidad física.
