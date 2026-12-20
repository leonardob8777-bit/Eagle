# Informe comunicado: Prepare y Apply en iOS 26

El 15 de diciembre de 2026, el usuario informó que **Prepare funcionó en
iOS 26**. Esta es una prueba física comunicada, distinta de la comprobación
local de compilación o de la admisión que muestra la app.

El 20 de diciembre el usuario confirmó que el tester usó un **iPhone 16 Pro**
y proporcionó el IPA instalado: `/Users/leonardobaptiste/Downloads/Eagle.ipa`,
SHA-256 `61ceb96055e4276bf60ec524cca51848cda1db282e339a16b14223d80a71c13d`.
Su `Info.plist` declara Eagle 1.0.7 (102), bundle
`com.leonardobaptiste.laracustom`. Es distinto del IPA 102 conservado en la
rama de integración (SHA-256 `973e3f12b86e1a0dd434ad31e555358f3ea4ca38ff97e7b42de006233a286afb`):
el ejecutable y otros recursos difieren, y el IPA aportado incluye
`libgrabkernel2.dylib`. La biblioteca está enlazada, pero el ejecutable no
importa `_grabkernel`, así que su presencia no demuestra que habilitara los
efectos comunicados. Los archivos del IPA llevan fecha interna del 5 de
diciembre; no se conoce su commit de origen. Falta la versión y
build exactas de iOS 26 y un diagnóstico del dispositivo; por tanto no se
asigna el resultado a iOS 26.0 ni a 26.0.1 por separado.

El usuario aclaró que en ese iPhone **también funcionaron Apply y otras
funciones**, no solo Prepare. El reporte positivo se conserva sin reducirlo a
Prepare. Todavía no se enumeraron las funciones concretas, el efecto visible
y Restore de cada una. El IPA aportado no es la build 103 y no prueba su
comportamiento físico.

En la rama de integración, Dock/Island Gallery, Custom Media y Aura bloquean
su renderer fuera de iOS 17/18. El ejecutable del IPA aportado contiene los
mensajes de esa puerta, pero su commit de origen aún no está identificado.
Hay que atribuir cada acción reportada a su ruta antes de modificar la matriz
de estas superficies. Passcode, Card y algunas preferencias usan puertas
distintas. La próxima prueba debe registrar función, efecto visible, lectura
posterior y Restore en el mismo iPhone y build de iOS.
