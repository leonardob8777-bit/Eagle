# Pausa de escritura experimental de PosterBoard — 20 de diciembre de 2026

La prueba aislada de la rama `experiment/eagle-kamui-quarantine-2026-12-19`
reprodujo una carrera en Restore: después de verificar el manifest de un
descriptor, otro escritor intercambió su UUID por el de un descriptor vecino.
La eliminación recursiva por ruta borró el vecino, dejó el elemento de Eagle
bajo otro nombre y comunicó éxito. El mismo hook reprodujo el fallo en el
puente de integración antes de esta contención. El laboratorio y su informe
están en el commit experimental `aee46dbb`, bajo
`docs/experiments/kamui-selective-restore-race-2026-12-20.md`.

## Contención en Eagle

- Kamui y worse_query conservan selección, instantánea diagnóstica y el
  comprobador de acceso con archivo temporal. La instantánea es de solo
  lectura; **Comprobar acceso** crea y elimina un archivo de prueba y no debe
  confundirse con ella.
- Galería deshabilita **Agregar a Fondos** para ambas rutas experimentales y
  explica la causa. El botón de un recibo anterior abre su estado diagnóstico;
  no intenta borrar el descriptor. Los recibos se conservan. El diagnóstico
  distingue el adaptador grabado en el recibo del adaptador de la versión
  actual, incluso si el iPhone cambió de versión desde la instalación.
- Los adaptadores Swift rechazan Install y Restore. Además, las dos entradas
  nativas compartidas por Kamui y worse_query rechazan antes de diario, copia,
  lease, borrado o limpieza de recibo. La prueba host invoca las cuatro
  entradas públicas y verifica el rechazo, el descriptor y el recibo intactos.
- El adaptador DarkSword y su admisión iOS 16/17/18/26.0–26.0.1 no cambian.
  La ruta de Crear con UUID guardado sigue siendo distinta: es solo escritura
  y la interfaz no promete lectura posterior ni Restore.

Una prueba de `renameatx_np` entre directorios privados del mismo volumen
evitó el borrado del vecino en el interleaving ensayado, pero todavía no
demuestra permisos del lease en iOS, comportamiento entre volúmenes, recuperación
tras caída ni exclusión de escritores con descriptores abiertos. No se habilitará
la importación experimental con ese resultado de host solamente. La puerta
PAC/EXC_GUARD y las pruebas físicas siguen separadas.

## Verificación de este corte

Pasaron el verificador del diario KAMUI (incluidos los cuatro rechazos nativos),
la recuperación del lease, los 13 casos de avisos de rutas, los 15 estados del
centro de Compatibilidad, el servicio diagnóstico y la cobertura de 1632
frases vietnamitas con paridad china y rusa. Una compilación Release sin firma
para iPhoneOS terminó correctamente con binario `arm64e`; la app compilada pasó
la comprobación de ausencia de componentes ejecutables Lara. No se generó IPA
ni se ejecutó el flujo en un dispositivo con App Group firmado. El laboratorio
de carrera sigue rojo intencionalmente hasta que exista un Restore seguro.
