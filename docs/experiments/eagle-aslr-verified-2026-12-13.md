# ASLR: estado y cambio verificados

Rama: `experiment/eagle-aslr-verified`, basada en
`experiment/eagle-native-clean-teardown` (`b61fbf85`). Esta revisión conserva
el interruptor existente de Tools y su efecto previsto.

Antes, `getaslrstate` leía `launchd` sin conocer si la lectura había fallado.
`toggleaslr` usaba una escritura de 32 bytes sin resultado comprobable,
actualizaba `aslrstate` con otra lectura no verificada y devolvía éxito incluso
cuando el cambio podía no haberse aplicado. La vista ignoraba ese resultado.

Ahora la lectura de estado devuelve éxito o fallo y solo actualiza el valor
guardado después de una lectura completa. El cambio calcula el nuevo bit a
partir de los flags actuales de `launchd`, exige una escritura comprobada con
comparación del valor anterior y vuelve a leer el valor exacto antes de
devolver éxito. La vista muestra «unknown» si no puede leer el estado, impide
usar el interruptor hasta que el motor esté listo e informa un cambio no
verificado. Si un fallo sucede después de la escritura, vuelve a intentar
leer el estado para mostrar el dato observable, pero mantiene el aviso de
fallo. No supone que un error significa que el kernel no cambió.

La dirección de `proc.p_flag` usa ahora `off_proc_p_flag`, que Eagle calcula
según la versión del sistema: `0x25c` en iOS 16 anterior a 16.4 y `0x454`
en las otras rutas configuradas. Ambas funciones rechazan el desplazamiento
sin inicializar, desalineado o fuera de `0x100…0x800` antes de localizar
`launchd` o tocar memoria. Este límite defensivo no demuestra que el
desplazamiento elegido sea correcto en una compilación de iOS no probada.

`verify_aslr_checked_toggle.py` ejecuta las dos funciones nativas reales con
flags y fallos de lectura/escritura simulados. Incluye una escritura que
modifica el valor antes de devolver fallo: la función conserva el estado
almacenado y la interfaz debe advertir que el resultado es incierto. También
comprueba los dos desplazamientos conocidos y que los valores ausentes o
inválidos no llegan a una lectura ni escritura. Además,
pasaron `verify_eagle_log_files.py`, que mantiene congelado el resto de
`utils.m`, y `verify_eagle_engine_native_boundary.py`. El inventario de
llamadas directas de `utils.m` pasa de 55 a 56 por una comprobación explícita
de que el motor está listo; no se añadió otro acceso al kernel fuera de la
ruta existente. La suite nativa comprueba el protocolo local, no el efecto
físico en `launchd`.

`verify_tools_access.py` y `verify_eagle_utility_preferences.py` siguen
congelando el resto de la vista Tools mediante la diferencia ASLR exacta. La
compilación Release iOS sin firma produjo un ejecutable `arm64e`.

Sigue pendiente una prueba en dispositivo con identidad y versión exactas,
lectura posterior y restauración. La escritura comprobada sigue operando
sobre un bloque de 32 bytes de DarkSword y no es atómica frente a cambios
concurrentes del kernel. No se amplió la compatibilidad ni se generó IPA.
