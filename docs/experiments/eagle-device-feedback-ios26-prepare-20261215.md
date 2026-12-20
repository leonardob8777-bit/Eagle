# Informe comunicado: Hide Island en una combinación no identificada

El 15 de diciembre de 2026 el usuario comunicó que un tester había ejecutado
Prepare en iOS 26. El 20 de diciembre añadió que también habían funcionado
Apply y otras funciones, y recordó inicialmente un iPhone 16 Pro. Después
aclaró expresamente que **no conoce con certeza el modelo ni la versión de
iOS**, que no sabe qué efecto produjo Apply ni si se probó Restore. Lo concreto
que recuerda es que se pudo **activar Hide Island** en una combinación que la
versión pública señalaba como no compatible. Se conserva la secuencia del
reporte, pero la última aclaración impide presentarlo como prueba confirmada
de Prepare, efecto visible y Restore en iOS 26 o en iPhone 16 Pro.

El usuario aportó el archivo instalado:
`/Users/leonardobaptiste/Downloads/Eagle.ipa`, SHA-256
`61ceb96055e4276bf60ec524cca51848cda1db282e339a16b14223d80a71c13d`.
Su `Info.plist` declara Eagle 1.0.7 (102), bundle
`com.leonardobaptiste.laracustom`. Es distinto del IPA 102 conservado en la
rama de integración (SHA-256
`973e3f12b86e1a0dd434ad31e555358f3ea4ca38ff97e7b42de006233a286afb`):
el ejecutable y otros recursos difieren. Sus archivos llevan fecha interna
del 5 de diciembre, pero no se encontró un commit de origen. Incluye y enlaza
`libgrabkernel2.dylib`; el ejecutable no importa `_grabkernel`, por lo que
la presencia de la biblioteca no demuestra que participara en la acción.

El ejecutable aportado contiene mensajes que limitan Dock Gallery, Island
Gallery y Aura a iOS 17/18. Hide Island usa una preferencia separada del
renderer de esos temas. La activación recordada puede corresponder a esa ruta,
pero no demuestra que la Isla se ocultara visualmente después de reiniciar ni
que Restore funcionara. No se amplía ninguna matriz a partir de este informe.
La próxima prueba necesita modelo, versión y build de iOS, IPA, acción exacta,
efecto visible y restauración en el mismo dispositivo.
