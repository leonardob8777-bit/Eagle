# Lara: evidencia de iPhone14,3 / 24B119

## Resultado recibido y alcance

El usuario aportó el diagnóstico `Eagle-Prepare-Diagnostic-20261227-150835.txt`,
generado el 27 de diciembre de 2026 a las 15:08:35 UTC, y una captura con las dos
líneas verdes de la tarjeta aislada de lara. La cabecera identifica Eagle
1.0.8 (125), `iPhone14,3`, iOS 27.2.0 (`24B119`) y contexto de ejecución
**LiveContainer**. Es evidencia de ese contexto concreto, sin atribuirle una
prueba adicional como aplicación nativa independiente.

La sesión actual comienza en la línea 2047. Contiene tres ejecuciones completas
de la prueba 2a que terminaron correctamente:

| Evidencia | Primera ejecución | Segunda ejecución | Tercera ejecución |
| --- | --- | --- | --- |
| Kernel y VFS/sandbox verificados | 2715–2716 | 3385–3386 | 4048–4049 |
| VFS inicializada | 2761 | 3428 | 4089 |
| Listado raíz, con 8, 8 y 9 entradas | 2771 | 3438 | 4100 |
| Sobrescritura de temporales propios | 2783 | 3450 | 4112 |
| Lectura POSIX de los ocho bytes | 2784 | 3451 | 4113 |
| Sandbox y fin de prueba | 2795–2796 | 3454–3455 | 4116–4117 |

Las pruebas de kernel incluyen lectura, escritura y restauración. La prueba de
archivos usa un destino temporal propio de 64 bytes y un origen de ocho bytes;
el registro acredita la lectura posterior. Cada sesión de kernel se cierra
después de la prueba aislada. Estas ejecuciones pertenecen a la misma sesión de
la aplicación: las posteriores registran que el sandbox ya estaba abierto, por
lo que no representan tres arranques independientes con escape nuevo.

## Fallos que también constan

La sesión anterior contiene `ncache verification failed` y fallo del listado de
`/`: `r=-1 count=0`, etapa `-3` (por ejemplo, líneas 1638–1648 y 2033–2043).
La sesión actual también registra un fallo de calibración `-10` en la línea
2104, seguido de un reintento y de las pruebas completas correctas indicadas
arriba. La causa de esos fallos no queda demostrada por este informe. Los PASS
posteriores no acreditan estabilidad en todos los intentos.

## Cambio de admisión

`EagleLaraKernelRoute` añade únicamente la pareja exacta
`iPhone14,3 / 24B119`, con iOS 27, a la lista de candidatos para intentar
Prepare 2b. No se amplía el soporte a otros modelos A15 ni a otros builds del
mismo teléfono. Se mantienen la prioridad de DarkSword y los perfiles exactos
de Terminus, y no se modifican sus motores ni Duo.

El informe todavía selecciona el diagnóstico kernel-only de Terminus y declara
`Prepare stage: not attempted in this app session`. Por tanto, confirma la
prueba aislada **2a**, pero **Prepare 2b queda pendiente de prueba física en
esta pareja**. Tampoco verifica efectos de Dock, Island o Aura, ni añade una
prueba de Card.

El modelo sigue clasificado como hardware sin Dynamic Island. Admitir lara para
Prepare no cambia esa clasificación ni permite efectos que requieran Island.

## Verificación local

`python3 scripts/verify_lara_prepare_routing.py` comprueba en el host la nueva
pareja exacta, el rechazo de modelos y builds vecinos, la prioridad de los
motores existentes, los permisos por capacidad y el rechazo de Island en
`iPhone14,3`. Usa stubs para la entrada nativa; no ejecuta el motor en el Mac.

Esta revisión no compila la aplicación, no genera un IPA y no realiza un commit.
