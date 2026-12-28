#ifndef LK_RC_COMPAT_H
#define LK_RC_COMPAT_H

// Compatibilidad de interfaz entre el RemoteCall de lara y el renderer de Eagle.
//
// El renderer (rc.m) fue escrito contra el RemoteCall de DarkSword, que declara
// tres accesores de estado que el RemoteCall de lara no tenia:
//   - creatingExtraThread : la sesion creo un hilo extra para la inyeccion
//   - healthy (getter isHealthy) : la sesion sigue viva
//   - lastCallTimedOut : la ultima llamada remota expiro
// Esta categoria se los agrega a lk_RemoteCall leyendo su estado existente,
// SIN tocar el inyector verificado (TaskRop/RemoteCall.m).

#import "TaskRop/lk_RemoteCall.h"   // RemoteCall -> lk_RemoteCall (via el prefijo)

@interface RemoteCall (LaraRendererCompat)
@property(nonatomic, readonly) bool creatingExtraThread;
@property(nonatomic, readonly, getter=isHealthy) BOOL healthy;
@property(nonatomic, readonly) BOOL lastCallTimedOut;
@end

#endif // LK_RC_COMPAT_H
