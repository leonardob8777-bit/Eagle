# Limpieza de controles heredados en Eagle

## Evidencia y decisión

Esta revisión se basa en las rutas y lecturas del código actual. Eagle no dispone de
telemetría de uso que permita afirmar que ningún usuario utilizó una opción en
versiones anteriores.

| Control de las capturas | Estado en la app actual | Decisión |
| --- | --- | --- |
| Ocultar separadores del registro | Lo leen la vista y el servicio de registros. | Trasladarlo al menú de Registros, conservando `loggerNoBS` y su migración. |
| Carpetas de apps como | Lo lee el explorador de archivos, que no tiene entrada en las pestañas actuales. | Ocultar el control por ahora; conservar `selectedFMAppsDisplayMode`, el explorador y sus pruebas. |
| Buscar dentro de carpetas | Lo lee el explorador desconectado de la navegación actual. La búsqueda recursiva puede ser costosa. | Ocultar el control; conservar `fmRecursiveSearch` y la implementación existente. |
| Archivos en las pestañas | Solo lo leía el interruptor de Ajustes; las pestañas actuales son Acceso y Personalizar. | Quitar el interruptor inerte; no borrar la preferencia guardada `showFMInTabs`. |
| Guardar primitivas KRW | Afecta la recuperación y transferencia de acceso del motor. | Mantener en Laboratorio, apagado por defecto. |
| Mantener RemoteCall de SpringBoard | Solo lo leía su interruptor en Laboratorio. | Quitar el interruptor inerte; conservar el valor guardado. |
| Permitir más de 10 iconos en Dock | El interruptor antiguo guardaba `rcDockUnlimited`, pero el control heredado leía otra clave y no era accesible desde la app actual. | Sustituirlo por un selector avanzado de 7 a 50 en Dock que use la operación de capacidad vigente; conservar la clave y no aplicar nada automáticamente. |

El código de `TweaksView`, el explorador y sus tipos auxiliares no se elimina en
esta revisión: Card y Passcode aún usan componentes de ese conjunto. Los
créditos de autores anteriores son atribución de procedencia, no dependencia
de ejecución, y permanecen.

## Verificación pendiente en dispositivo

La compilación y las pruebas de código pueden comprobar el recorrido y los
límites de la nueva acción de Dock. La cantidad visible de iconos, su
persistencia y la restauración después de un respring requieren una prueba
física por versión de iOS. Eagle debe presentar esa operación como
experimental hasta tener esos resultados.
