# EXC_GUARD: vinculación bidireccional de hilo y CPU (laboratorio)

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-guard-receipt-next-2026-12-14`, desde `d7c8a97f`.
Este cambio modifica únicamente el recibo y el adaptador experimentales y
sus fixtures. No incluye sus headers en `thread.m` o `RemoteCall.m`, ni cambia
Prepare, las matrices públicas, Apply o Restore de Eagle.

## Fallo reproducido

El recibo anterior exigía `cpu.active_thread == thread` para un plan con
`cpu.pending_ast`, pero no comprobaba que
`thread.machine.cpudatap == plan.cpu_data`. La caracterización de la función
real `rc_ios16_clear_guard_ast_from_cpu` ya había mostrado que una CPU puede
cambiar de hilo durante la resolución de `cpuData`. El fixture nuevo modeló
la dirección complementaria: el hilo ya apunta a otra CPU mientras la CPU
registrada todavía informa ese hilo como activo. Antes del cambio,
`eg_build_plan` aceptó el plan obsoleto y el fixture terminó con código 134 en
`test_stale_thread_cpu_binding_is_rejected`.

## Corrección aislada

`EGOps` añade una lectura con error explícito de `thread.machine.cpudatap`.
Para los planes con CPU, cada comprobación de identidad exige las dos
igualdades: el hilo apunta a `plan.cpu_data` y esa CPU informa el mismo hilo
activo. Se repite al construir el plan, capturarlo, antes de cada escritura y
restauración y en las comprobaciones finales ya existentes. La ausencia del
callback rechaza un plan con CPU; los planes sin CPU conservan su ruta actual.
El adaptador DarkSword candidato usa `ds_kread_checked` y un offset que debe
validarse por build antes de una conexión real. El inventario de fuentes fija
que `RemoteCall.m` usa hoy `0x140` para el campo de iOS 16.

El fixture confirma tres resultados diferentes: la construcción con vínculo
obsoleto se rechaza; una migración tras Capture produce rechazo limpio de
Apply sin escribir; una migración tras Apply conserva el recibo incierto y
bloquea Restore, release y teardown hasta resolver la identidad. La prueba de
sesión comprueba esta última política con el conjunto iOS 16 de hasta ocho
hilos para launchd.

## Pruebas y límite

- `python3 scripts/verify_guard_receipt_candidate.py` pasó en macOS,
  AddressSanitizer/UndefinedBehaviorSanitizer y sintaxis iPhoneOS `arm64e`;
  recorrió 128 layouts derivados de `offsets_init()` y conservó los cuatro
  rechazos A10 iOS 18.4–18.5.
- `python3 scripts/verify_guard_darksword_adapter.py` pasó lecturas
  comprobadas, offset ausente, vínculo distinto, sanitizadores y sintaxis
  `arm64e`.
- `python3 scripts/verify_guard_session_candidate.py` pasó la admisión de
  ocho hilos, rechazo limpio, cuarentena tras migración y el inventario de
  cuatro inyecciones y siete limpiezas productivas.
- La compilación completa Release iOS sin firma terminó con código cero;
  `file` identificó el ejecutable como Mach-O `arm64e`. La inspección del
  bundle no encontró los headers ni los fixtures del laboratorio. Persisten
  33 advertencias de aislamiento de actor en Prepare, ajenas a este cambio.

Son pruebas de un candidato **fuera del motor activo**. Dos lecturas sucesivas
no inmovilizan el hilo ni la CPU; ambos pueden cambiar después de la última
comprobación. Falta un dueño real de handler, hilo y CPU durante toda la sesión,
lectura posterior de la limpieza y propagación de resultados por las cuatro
inyecciones, siete limpiezas y rutas `pending_ast`. `clearguardexc` y
`rc_ios16_clear_guard_ast_from_cpu` siguen sin comunicar fallo. El layout A10
incoherente sigue rechazado. No se ejecutó una excepción Mach ni Restore en
iPhone; no se generó IPA ni se amplió compatibilidad con iOS 26.
