# Aura lara: comprobaciones de identidad y concurrencia (131)

La ruta de Apply y Restore recibida quedó guardada en `58d673f8`, sobre
`9993b2ea`. El usuario confirmó que la obtención del panic log queda con su
otra IA y pidió continuar sin esperarlo.

## Ajuste de estabilidad

- La lectura del PID de SpringBoard usa la reserva de sesión y el mismo
  bloqueo que las demás operaciones de lara. En el hilo principal intenta
  reservarlo sin esperar; devuelve «ocupado» si otra operación lo retiene.
- Una consulta fallida de lara no intenta después el motor DarkSword.
- «Ocupado» no se interpreta como un reinicio de SpringBoard. La reconciliación
  conserva los datos guardados y una petición nueva se rechaza antes de Apply.
  Si no se puede comprobar un resultado, queda sin verificar y se activa el
  bloqueo de seguridad existente.
- Los informes de Aura utilizan el último PID guardado y no hacen otra lectura
  nativa. Abrir Aura sin efectos guardados tampoco consulta el PID para
  reconciliar. Los intentos repetidos y el bloqueo de seguridad se comprueban
  antes de capturar la identidad de una nueva petición.

El renderer, el inyector, los perfiles y offsets, los motores DarkSword y
Terminus y el motor de firma no forman parte de este cambio. Apply sigue
abriendo, aplicando y cerrando la sesión como antes, bajo su bloqueo existente.

Estos cambios corrigen concurrencia observada en el código. Sin el panic log
no establecen la causa del reinicio ni acreditan estabilidad física en iOS 27.

## Validación local

Pasaron `verify_aura_busy_identity.py`, `verify_lara_prepare_engine.py` y
`verify_vfs_operation_gate.py`. Comprueban contención real del bloqueo en el
Mac, manejo de identidad ocupada, conservación de metadatos y reservas de
sesión con un shim simulado. No cargan el motor nativo ni modifican un teléfono.
La única compilación Release terminó con `BUILD SUCCEEDED`, build `131`,
condición `EAGLE_TEST_IPA` y firma desactivada. Registro:
`/private/tmp/eagle-aura-stability-131-build.log`. Hubo cuatro avisos; ninguno
localizado en los archivos Swift modificados en este ajuste.

El IPA de prueba se empaqueta como
`build/Eagle-Test-Lara-Aura-Stability-131.ipa`, con firma ad hoc para su posterior
instalación mediante el flujo habitual del tester. No se ha instalado ni
verificado en un teléfono durante esta sesión.

## Tester steps (English)

1. Open Eagle and tap **Prepare**. Wait until access is ready.
2. Open **Aura Studio** → **Island** → **Glow**.
3. Choose a color and tap **Apply** once.
4. Check that the color appears. Wait one minute.
5. Tap **Restore** once. Check that the Island returns to normal.
6. Report the iPhone model, iOS version, visible result, and whether the phone
   restarted after Apply or Restore. Share the Aura report if available.

If Eagle says another operation is still running, wait for it to finish before
trying again. This build has not yet been verified on a physical iPhone.
