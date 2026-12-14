# Matriz de offsets EXC_GUARD: auditoría estática y compilada

Rama aislada `experiment/eagle-guard-offset-matrix-2026-12-14`, derivada de
`integration/eagle-stability-2026-12-13` en `49b11c29`. No cambia
`offsets.m`, `thread.m`, Prepare, compatibilidad ni datos de usuario.

## Hallazgo reproducido

`scripts/verify_guard_exception_offset_matrix.py` extrae de `offsets_init()`
las **115 asignaciones reales** a los cuatro offsets de excepción y `thread.ast`, y conserva
sus condiciones `if`. Compila el fragmento como C y lo ejecuta para 16
versiones de iOS y ocho perfiles de familia CPU. El verificador exige que
la extracción cubra todas las asignaciones y que `thread.m` siga usando los
campos analizados. El offset AST alimenta también el fixture de recibos con
las distancias de los campos del código activo. La matriz es sintética: una combinación en ella no equivale
a soporte real de modelo, build o efecto.

| Versión | Familia | `code` | `os_reason` | `exception_type` | Geometría |
| --- | --- | ---: | ---: | ---: | --- |
| 18.4 y 18.5 | A10 | `0x358` | `0x320` | `0x324` | Desajuste de `0x30` bytes |
| 18.4 y 18.5 | A12/base | `0x328` | `0x320` | `0x324` | Contigua |
| 18.4 y 18.5 | A13 | `0x338` | `0x330` | `0x334` | Contigua |
| 18.4 y 18.5 | A15 | `0x340` | `0x338` | `0x33c` | Contigua |
| 18.4 y 18.5 | A17 | `0x390` | `0x388` | `0x38c` | Contigua |
| 18.4 y 18.5 | A18 | `0x398` | `0x390` | `0x394` | Contigua |
| 18.6 y 18.6.2 | A10/base | `0x330` | `0x328` | `0x32c` | Contigua |
| 18.7.1 | Todos los perfiles | Según SoC | `code − 8` | `code − 4` | Contigua en el código |
| 26.0 y 26.0.1 | Todos los perfiles | Según SoC | `code − 8` | `code − 4` | Contigua en el código |

La ruta anterior a iOS 18.4 escribe sólo `off_thread_guard_exc_info_code`;
el verificador comprueba que no sea cero para cada combinación antigua.
`offsets.m` introduce el formato nuevo desde 18.4. En el bloque A10 asigna
`off_thread_mach_exc_info_code = 0x358` pero no reasigna razón ni tipo; ambos
heredan los valores base `0x320` y `0x324`. El bloque 18.6 reinicia los tres
campos juntos y elimina este desajuste en la matriz. El bloque 26.0 también
los reinicia juntos. Esto **no** demuestra que Prepare funcione en iOS 26.

`TaskRop/thread.m` escribe razón y tipo de 32 bits y código de 64 bits antes
de activar `AST_GUARD`; la limpieza lee razón y tipo para decidir si borra
el código. El desajuste puede escribir o leer un campo ajeno y dejar un estado
incorrecto. El [header público de XNU 11417.101.15](https://github.com/apple-oss-distributions/xnu/blob/xnu-11417.101.15/osfmk/kern/thread.h)
declara `mach_exc_info` en el orden `os_reason`, `exception_type`, `code`,
`subcode`, consistente con la geometría de los demás perfiles. Ese header
no verifica el desplazamiento absoluto de una build A10 de iOS 18.4/18.5.

## Límite de la corrección

Si `0x358` fuera el desplazamiento correcto de `code`, los desplazamientos
contiguos serían `0x350` y `0x354`. No hay kernelcache ni prueba física de
una build A10 exacta en esta auditoría para confirmar esa premisa. Tampoco
hay un recibo integrado en las escrituras y restauraciones de `thread.m` y
todos sus llamadores. Cambiar dos números ahora podría desplazar el daño a
otros campos. La decisión es mantener el motor actual y no alterar las puertas
de compatibilidad basándose sólo en esta matriz.

Para promover una corrección se requiere una build A10 específica: verificar
el layout de `thread` en su kernelcache, demostrar el resultado de Prepare y
la restauración en dispositivo, y conectar el recibo de excepción descrito en
[`eagle-guard-receipt-candidate-2026-12-13.md`](eagle-guard-receipt-candidate-2026-12-13.md)
antes de considerar seguras las escrituras. La matriz sirve como prueba de
regresión del código, no como validación física.

## Ejecución

```sh
python3 scripts/verify_guard_exception_offset_matrix.py
python3 scripts/verify_guard_exception_offset_matrix.py --strict
```

El modo normal termina en cero únicamente si la anomalía conocida es la única
de la matriz. `--strict` termina en uno mientras exista cualquier anomalía;
es útil para una revisión posterior, no está conectado al flujo de usuarios.
No se generó IPA ni se ejecutó Prepare.
