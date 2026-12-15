# Laboratorio: originales de Styles y Passcode directo

La reproducción inicial se hizo sobre `8c7b9db2` en la rama aislada
`experiment/eagle-passcode-style-baseline-2026-12-15`. El laboratorio solo
añade un fixture y este informe; no modifica el target de Eagle ni las copias
de usuarios. La rama de integración corrigió después la limpieza de Styles
en `d774aea4` y la comunicación de su estado incierto en `672641d0`.
No se generó IPA para esta revisión.

## Reproducción

`python3 scripts/verify_passcode_style_presence_lab.py` compila el
`EaglePasscodeThemeManager` y el método `CompletePasscodeOriginalStore.clear()`
reales, con rutas temporales. El fixture serializa el formato real de
`OriginalPasscode.plist`, sitúa los bytes del tema de Styles en el dígito y
llama al `applyImage` directo. El gestor directo conserva esos bytes ya
tematizados como su «original»; su Restore vuelve al tema de Styles. La
escritura de Styles se representa mediante el estado final de su secuencia,
no ejecuta el escritor de archivos del sistema ni prueba un dispositivo.
El primer Apply directo sin historial también pasa y captura los bytes
presentes al inicio.

El mismo fixture extrae el `clear()` actual de Styles. En la ruta normal retira
el registro. Una eliminación fallida inyectada se comunica con un error y deja
el registro presente. Otra falla inyectada después de retirar el archivo
también se comunica con un error, aunque el registro ya no esté: por eso no
es seguro recomendar un nuevo Restore a ciegas. El fixture de recuperación
de Styles comprueba además el resultado agregado de Passcode, Card y fondos;
ninguna de estas pruebas reproduce el efecto en un dispositivo.

## Guardia explorada y veto

La lectura pasiva de laboratorio en
`scripts/fixtures/EaglePasscodeStyleOriginalPresence.swift` detecta la
presencia de `OriginalPasscode.plist` antes de una **primera** copia directa.
Reconoce `EagleCompleteStyles` como autoridad cuando existe con marcador
válido; el directorio `LaraCompleteStyles` residual queda eclipsado tras la
migración, igual que en `EagleStyleRecoveryStorage`. Un marcador dañado,
un enlace simbólico o un error de lectura producen estado incierto. La
consulta no llama a `storage.url(for:)`, que prepararía y podría migrar datos.
El fixture verifica primer uso, Lara antes de migrar, Eagle tras migrar,
limpieza normal, marcador dañado y fallos antes y después de retirar el
registro.

**Veto de integración:** la mera presencia del registro bloquearía al usuario
que acaba de restaurar los dígitos pero cuyo `clear()` informó un fallo.
Además, si el registro se perdió, su ausencia no demuestra que el dígito sea
de fábrica. Styles existía antes del almacén `OriginalPasscode` y de Undo;
los registros históricos incompletos no permiten reconstruir procedencia.
Decodificar `LastChange` o `PendingChange` por cada dígito tampoco es un atajo:
pueden incluir fondos de cientos de MiB y afectaría memoria y disponibilidad.
Una simple guardia por presencia queda solo como diagnóstico, fuera de
`EagleSources` y sin llamada desde producción.

La corrección posterior hizo `clear()` lanzable y añadió un resultado parcial
específico si falla después de restaurar los dígitos. Card y fondos todavía se
intentan, Undo se conserva y el aviso no presume que el registro continúe
presente. Véase [la revisión de limpieza](eagle-styles-passcode-restore-cleanup-2026-12-15.md).

## Diseño pendiente

Para operaciones nuevas, Styles necesitaría publicar antes de tocar cada
dígito un recibo pequeño, durable y ligado a ruta exacta, variante y hash
del estado previo. Ese recibo debe distinguir estado activo, restaurado e
incierto sin adjudicar origen de fábrica a un respaldo histórico ambiguo.
Passcode directo tendría que verificar toda la selección antes del primer
write, conservar los respaldos directos existentes y rechazar un recibo
presente pero corrupto. Después harán falta pruebas físicas de Apply y Restore
de Styles; este laboratorio establece el riesgo de procedencia y los límites
de una solución propuesta.

El [gate de procedencia posterior](eagle-passcode-style-provenance-gate-2026-12-15.md)
fija el caso rojo y documenta por qué la ausencia de este registro tampoco
autoriza sembrar un «original» directo.
