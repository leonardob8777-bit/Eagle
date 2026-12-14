# Diagnóstico pasivo para preparar pruebas de iOS 26

El laboratorio anterior `lab/iphone16pro-ios26` ya contiene una sonda de hosts
de una sola vez para `iPhone17,1` / iOS 26.0. Se conservó sin mezclarla: aunque
no instala una vista, su transporte RemoteCall crea un hilo en SpringBoard y
ejecuta getters privados. Es un experimento activo que aún necesita un
dispositivo físico y no demuestra Apply ni Restore.

Esta rama añade al **Resumen de soporte** y al **Reporte de preparación** un
estado pasivo de la sesión actual: Prepare iniciado/en curso/listo/fallido,
offsets, sandbox, sesión de SpringBoard, bloqueo de seguridad remota y puerta
local del renderer Dock/Island. Leer ese estado no inicia Prepare, no abre
RemoteCall y no consulta SpringBoard. La versión y build exactas del dispositivo
ya aparecen en ambos informes. El estado es una fotografía de la app cuando se
comparte o crea el informe; tras un reinicio debe recogerse otro informe.

El resultado `Prepare stage: ready` solo indica la preparación publicada por
Eagle. Las líneas de offsets, sandbox y sesión son banderas de la app: pueden
conservar datos de una preparación fallida y no validan el kernel ni el proceso
SpringBoard al compartir el informe. En iOS 26, la línea del renderer sigue
indicando bloqueo aunque Prepare haya terminado. En un Simulator la línea
indica `blocked [simulator]`, incluso si la versión es 17/18. No se amplían
las matrices ni se desbloquea Apply/Restore.

## Secuencia para testers

1. Compartir **Resumen de soporte** antes de Prepare. Guardar modelo, iOS y
   build, y la puerta local de efectos.
2. Ejecutar Prepare una vez y compartir el nuevo resumen y el **Reporte de
   preparación**. Si hay reinicio, fallo o bloqueo, detener esa ronda.
3. Solo cuando Prepare sea estable en esa combinación exacta, estudiar la sonda
   activa de hosts del laboratorio previo bajo el protocolo de sesión y
   cuarentena. Un host encontrado habilita una prueba posterior aislada, no el
   soporte general.
4. Probar por separado un tema estático de Dock, lectura posterior y Restore;
   repetir para Island y Aura. Incluir un control iOS 18 antes de promover una
   puerta. Foto, video y otras funciones requieren sus propios resultados.

`verify_ios26_passive_readiness.py` ejecuta el formateador real con estados
simulados de iOS 18 e iOS 26; `verify_prepare_support_description.py` conserva
la separación de Prepare y renderer. Ninguno ejecuta SpringBoard ni un motor
nativo. La compilación Release iOS sin firma terminó con salida cero y produjo
un ejecutable `arm64e`. Falta validación física antes de usar este diagnóstico
para ampliar compatibilidad; no se generó IPA.
