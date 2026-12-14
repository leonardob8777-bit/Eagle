# Capacidad ASLR del motor seleccionado

Rama de laboratorio: `experiment/eagle-aslr-engine-capability`, desde
`e36002de`. Esta iteración mueve el control ASLR de Tools al contrato opcional
`EagleASLRControl` de `EaglePrepareEngine`. DarkSword conserva la implementación
nativa actual. Un motor que no anuncie esta capacidad devuelve indisponible y
Tools desactiva los controles; no existe una ruta de respaldo a DarkSword.

`EagleAccessManager` exige que Prepare esté listo, captura el motor seleccionado
y llama solo a su capacidad ASLR. `EagleToolsAccess` vuelve a comprobar ambas
condiciones antes de leer o solicitar un cambio. Tools presenta estado desconocido
si no puede verificar la lectura y conserva el aviso de resultado incierto tras
un fallo de cambio. La selección no afirma que otro motor esté implementado:
el registro de producción todavía contiene solo DarkSword.

El adaptador DarkSword serializa entre sí las lecturas y los cambios ASLR para
que el valor C global `aslrstate` se consulte junto al resultado de su operación.
Ese `NSLock` **no serializa Prepare ni la vida del acceso kernel**. La puerta
`dsready` y las comprobaciones nativas siguen siendo necesarias; una carrera con
la pérdida de acceso puede devolver un resultado incierto. No se ha añadido un
lease de sesión kernel ni una afirmación de atomicidad frente a cambios externos.

`verify_prepare_engine_components.py` compila los métodos reales del manager
con motores simulados y comprueba el cambio entre uno con ASLR, uno sin ASLR y
otro con ASLR, incluso mientras `dsready` es verdadero. El segundo no llama a
la capacidad del primero. `verify_tools_access.py` comprueba que la capa Tools
no invoca el manager si falta preparación o capacidad. El fixture C existente
`verify_aslr_checked_toggle.py` comprueba las lecturas, escrituras y fallos
nativos; `verify_eagle_engine_native_boundary.py` vigila el inventario de
llamadas directas. También pasaron `verify_prepare_cleanup.py`,
`verify_eagle_utility_preferences.py`, `verify_eagle_core_module_build.py` y
`git diff --check`. La compilación
Release iOS sin firma produjo un ejecutable Mach-O `arm64e`. Ninguna de estas
pruebas demuestra el efecto en un iPhone.

La siguiente prueba física necesita modelo, build exacta, lectura previa,
resultado del cambio, lectura posterior y restauración. No se incorporó un
motor externo ni se revisaron derechos para redistribuir código ajeno en esta
iteración; la evaluación de procedencia sigue en
[sustitución del motor](eagle-native-engine-replacement-2026-12-13.md).
