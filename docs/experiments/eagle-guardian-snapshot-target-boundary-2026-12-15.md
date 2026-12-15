# Destinos de recuperación de Styles y Guardian

Fecha: 15 de diciembre de 2026. Rama aislada:
`experiment/eagle-guardian-path-boundary-20261215`.

## Hallazgo y cambio

`EagleGuardianCheckpoint.verifiedSnapshot()` comprueba el formato, el hash de
su payload y el manifiesto, pero esos hashes se pueden recalcular junto con un
checkpoint modificado. La validación anterior solo exigía rutas absolutas sin
`../`. Un payload de Passcode o Card podía indicar otro archivo regular y
llegar a `EagleAccessManager.overwriteFile` por `restoreSnapshot`. El mismo
writer de `restoreSnapshot` sirve a Undo, cuyo registro es otro archivo del
contenedor. La reproducción de laboratorio pasó por el verificador real del
checkpoint y llegó a los dos writers con rutas de prueba fuera de TelephonyUI
y Wallet. Esta ruta requiere que alguien pueda modificar los archivos de
recuperación de la app; no implica ejecución remota por sí sola.

Antes de escribir un solo dígito, el Restore de Passcode compara **todas** las
rutas del snapshot con los targets actuales descubiertos en la caché
TelephonyUI y exige el límite de 8 MiB por imagen. Si el sistema cambió de
versión o diseño y una ruta ya no es un target actual, ese componente falla y
conserva el snapshot para revisión; no escribe en una ruta antigua por su
nombre solamente.

El Restore de Card acepta únicamente los tres nombres de imagen que ya usa
Eagle, dentro de las cuatro raíces Wallet Cards existentes y con máximo dos
directorios internos. Comprueba que esos directorios internos no sean enlaces
simbólicos y que el archivo final sea regular con un solo enlace. Permite un
checkpoint de otra tarjeta que siga presente dentro de esa familia, aunque
ya no sea la primera tarjeta que encuentra la interfaz. El writer conserva su
lectura, rollback y comprobación de resultado existentes.

## Evidencia y límites

`scripts/verify_guardian_target_boundary.py` compila los métodos reales del
checkpoint y de ambos Restore con writers de prueba en un directorio temporal.
Antes del cambio terminó en **RED**: el checkpoint forjado llegó a ambos
writers. Tras el cambio pasó con un lote mixto de Passcode, rutas externas,
payload Passcode mayor de 8 MiB, traversal y directorio Wallet enlazado
rechazados antes de escribir; también
pasaron los destinos actuales y una tarjeta anterior de la familia Wallet.
Las comprobaciones de lecturas de recuperación, eliminación selectiva y
traducciones pasaron. El build Release iPhoneOS sin firma se registra por
separado; no hay prueba física de efecto ni IPA en este experimento.

Un checkpoint cuyo destino ya no existe o no pertenece al diseño actual queda
con error recuperable. El cambio no borra ese checkpoint ni convierte un hash
de Guardian en prueba de origen de fábrica. La ruta de Passcode todavía depende
del descubrimiento de TelephonyUI y del control de tipo del writer para los
archivos dentro de esa caché; la ruta de Card confía en las raíces Wallet que
ya usa `firstCard()` y comprueba los segmentos internos del snapshot.
