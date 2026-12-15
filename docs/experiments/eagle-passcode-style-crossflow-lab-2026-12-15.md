# Laboratorio: originales de Styles y Passcode directo

Base: `8c7b9db2`. Rama aislada: `experiment/eagle-passcode-style-baseline-2026-12-15`.
Este commit solo añade un fixture y este informe. No modifica el target de Eagle,
el motor, las copias de usuarios ni la ruta Restore. No se generó IPA.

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

El mismo fixture extrae `clear()` de Styles. En la ruta normal retira el
registro. Con el directorio sin permiso de escritura, `clear()` retorna sin
error y el registro persiste. En producción `restoreOriginals()` restaura
primero los dígitos, llama a ese `clear()` y devuelve `true`; la interfaz puede
comunicar «Original digits restored» pese a que la retirada del registro
falló. El fixture prueba el fallo de limpieza y la lógica de retorno;
no reproduce la restauración completa de Card y fondos en un dispositivo.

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
limpieza normal, marcador dañado y limpieza fallida.

**Veto de integración:** la mera presencia del registro bloquearía al usuario
que acaba de restaurar los dígitos pero cuyo `clear()` falló silenciosamente.
Además, si el registro se perdió, su ausencia no demuestra que el dígito sea
de fábrica. Styles existía antes del almacén `OriginalPasscode` y de Undo;
los registros históricos incompletos no permiten reconstruir procedencia.
Decodificar `LastChange` o `PendingChange` por cada dígito tampoco es un atajo:
pueden incluir fondos de cientos de MiB y afectaría memoria y disponibilidad.
Una simple guardia por presencia queda solo como diagnóstico, fuera de
`EagleSources` y sin llamada desde producción.

No se cambió `clear()` a `throws` en esta ronda. Si falla tras restaurar los
dígitos, Card y fondos todavía deben intentarse y el resultado debe reflejar
un estado parcial; además debe conservarse el registro para reintento. Un
`throw` aislado alteraría la ruta Restore que ya fue probada físicamente y
necesita fixture de resultado completo/parcial antes de entrar a integración.

## Diseño pendiente

Para operaciones nuevas, Styles necesitaría publicar antes de tocar cada
dígito un recibo pequeño, durable y ligado a ruta exacta, variante y hash
del estado previo. Ese recibo debe distinguir estado activo, restaurado e
incierto sin adjudicar origen de fábrica a un respaldo histórico ambiguo.
Passcode directo tendría que verificar toda la selección antes del primer
write, conservar los respaldos directos existentes y rechazar un recibo
presente pero corrupto. Restore de Styles debe verificar retirada del registro
y emitir resultado parcial cuando proceda, sin omitir Card o fondos. Después
harán falta compilación y pruebas físicas de Apply y Restore; este laboratorio
solo establece el fallo y los límites de una solución propuesta.
