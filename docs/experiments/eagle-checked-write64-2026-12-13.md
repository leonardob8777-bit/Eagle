# Escritura comprobada de un campo kernel de 64 bits

Rama: `experiment/eagle-checked-kernel-write64`, derivada de
`integration/eagle-stability-2026-12-13` (`e36002de`). Esta revisión añade
`ds_kwrite64_checked_compare` al adaptador DarkSword. Ningún consumidor la usa
todavía; no cambia las escrituras heredadas ni una ruta de Prepare o efectos.

La operación exige un destino alineado y un bloque de 32 bytes dentro de un
rango de kernel válido. Bajo el mutex KRW de DarkSword, selecciona el destino,
lee los 32 bytes completos, compara el campo de ocho bytes, modifica solo ese
campo si difiere y vuelve a leer exactamente ocho bytes. Si el valor ya es el
deseado, omite la escritura y aun así exige lectura posterior. Devuelve
`false` ante fallos de selección, lectura, longitud, comparación, escritura,
verificación o mutex.

**`false` no prueba que el kernel siga intacto.** El transporte puede haber
escrito antes de informar un error. El mutex solo serializa operaciones de
Eagle que usan ese mutex; no impide cambios concurrentes del kernel en los
otros 24 bytes que se reescriben. Cada futuro llamador deberá mantener un
recibo, comprobar identidad y conservar en cuarentena cualquier mutación
incierta. La primitiva no basta por sí sola para restaurar `EXC_GUARD` o un
redirect de vnode.

`verify_darksword_checked_write64.py` compila la función nativa real con
sockets simulados. Comprueba lectura fallida o corta, comparación distinta,
escritura fallida antes y después de mutar, lectura posterior fallida/corta o
distinta, caso sin escritura y dos escrituras concurrentes. También pasó la
prueba anterior de 32 bits, la de lectura comprobada, el control de fuente
nativa y el límite de dependencias. La compilación Release iOS `arm64e` sin
firma comprueba integración de encabezado y símbolo; ninguna de estas
pruebas ejecuta DarkSword ni verifica memoria kernel de un dispositivo.
