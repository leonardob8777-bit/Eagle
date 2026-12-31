#!/bin/bash
# Generador del renderer sellado de lara.
# Lee (sin modificar) el renderer original de Eagle y produce una copia sellada
# en LaraKRW/ que, compilada bajo LaraKRW_prefix.h, se enlaza al transporte de
# lara (lk_RemoteCall / lk_remote_msg / lk_ds_*) en vez del de DarkSword.
#
# No toca kexploit/ (solo lo lee). Regenerable: volver a correr este script.
set -euo pipefail

ROOT="/Users/leonardobaptiste/Documents/Codex/Eagle-Aura-Eagle-Fix-108-112"
SRC="$ROOT/EagleSources/kexploit/pe/rc.m"
OUTDIR="$ROOT/EagleSources/LaraKRW"
OUT="$OUTDIR/lk_rc_lara.m"
HDR="$OUTDIR/lk_rc_externs.h"

[ -f "$SRC" ] || { echo "ERROR: no existe $SRC"; exit 1; }

# -------------------------------------------------------------------------
# 1) Extraer los nombres de funciones EXTERNAS (no-static) que define rc.m.
#    Solo esas chocan con la copia de DarkSword; hay que renombrarlas a lk_*.
#    Los static son de archivo (no colisionan) y no se tocan.
# -------------------------------------------------------------------------
# Ya renombradas por LaraKRW_prefix.h, o declaraciones de libc: excluir.
EXCLUDE="ptrace wake_up_daemon find_process_pid proc_find_by_name"

names=$( {
    # (a) funciones no-static por tipo de retorno conocido (cubre las no-eagle:
    #     enable_jit, five_icon_dock, youtube_tweak, etc.).
    grep -E '^(int|void|bool|uint64_t|uint32_t|CGFloat|CGRect|double|NSString|UIImage|NSInteger|id|char|const char|size_t|pid_t|mach_port_t) +\*?[a-zA-Z_][a-zA-Z0-9_]* *\(' "$SRC" \
      | grep -v ';[[:space:]]*$' \
      | sed -E 's/.*[^A-Za-z0-9_]([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*\(.*/\1/'
    # (b) TODOS los identificadores eagle_* de rc.m Y de su cabecera rc.h.
    #     rc.h declara la API publica del renderer, incluidas funciones cuyo
    #     CUERPO vive en OTRA cabecera (p.ej. eagle_set_battery_aura_direct,
    #     definida en views/new/EagleBatteryDirectRenderer.h) y que por eso no
    #     aparecen en el cuerpo de rc.m. nm sobre rc.o confirma que rc.m no
    #     llama a NINGUNA funcion eagle_ externa (0 indefinidas), asi que
    #     renombrarlas todas es seguro: no hay llamada externa que romper. Un
    #     #define ademas NO altera el contenido de literales de cadena.
    grep -ohE '\beagle_[A-Za-z0-9_]+' "$SRC" "${SRC%.m}.h"
  } | sort -u )

{
  echo "#ifndef LK_RC_EXTERNS_H"
  echo "#define LK_RC_EXTERNS_H"
  echo "// GENERADO por scratchpad/gen_lara_renderer.sh — NO editar a mano."
  echo "// Renombra las funciones externas del renderer de Eagle (rc.m) al"
  echo "// espacio sellado de lara (lk_), para que la copia sellada no choque"
  echo "// con la copia de DarkSword. Los selectores/controladores ObjC que"
  echo "// el renderer toca dentro de SpringBoard NO cambian."
  echo ""
  echo "// Categoria ObjC: renombrar su nombre de bucket para no duplicar la de"
  echo "// DarkSword al compilar rc.m dos veces (los selectores no cambian)."
  echo "#define MediaAnalysis lk_MediaAnalysis"
  echo ""
  for n in $names; do
    skip=0
    for e in $EXCLUDE; do [ "$n" = "$e" ] && skip=1; done
    [ $skip -eq 1 ] && continue
    if [ "$n" = "set_dock_icon_count" ]; then
      # The transport's legacy helper already owns lk_set_dock_icon_count.
      # Only the cloned UIKit renderer uses this separate entry point.
      printf '#undef set_dock_icon_count\n'
      printf '#define set_dock_icon_count lk_eagle_set_dock_capacity\n'
      continue
    fi
    printf '#define %s lk_%s\n' "$n" "$n"
  done
  echo ""
  echo "#endif // LK_RC_EXTERNS_H"
} > "$HDR"

echo "== $HDR =="
echo "   funciones renombradas: $(grep -c '^#define' "$HDR")"

# -------------------------------------------------------------------------
# 2) Producir la copia sellada lk_rc_lara.m:
#    - cabecera con los dos includes de sellado (prefijo ABI + renombres)
#    - cuerpo de rc.m con rutas de #import corregidas (vive en LaraKRW/)
#    - iOS 27 abierto mapeándolo al camino de iOS 26
# -------------------------------------------------------------------------
{
  echo "// =============================================================="
  echo "// lk_rc_lara.m  —  GENERADO por scratchpad/gen_lara_renderer.sh"
  echo "// Copia sellada del renderer de Eagle (EagleSources/kexploit/pe/rc.m)"
  echo "// compilada contra el transporte de lara. NO editar a mano:"
  echo "// regenerar con el script. El original en kexploit/ no se modifica."
  echo "// =============================================================="
  echo "#include \"LaraKRW_prefix.h\"   // ds_*/remote_*/RemoteCall -> lk_* (backend lara)"
  echo "#include \"lk_rc_externs.h\"    // eagle_*/etc -> lk_* (no chocar con DarkSword)"
  echo ""
  perl -0777 -pe '
    # --- Imports relativos -> nombre simple ---
    # Xcode resuelve los #import entre comillas por su NOMBRE de archivo (header
    # map del target), sin importar en que carpeta viva el archivo. rc.m ya usa
    # asi sus imports simples (pac.h, rc.h, RemoteCall.h, PrivateAPI.h, etc.), que
    # dejamos intactos. Solo hay que aplanar los imports RELATIVOS, porque una
    # ruta ../ se resuelve respecto a esta copia (LaraKRW/) y apuntaria mal.
    s{#import "\.\./darksword\.h"}{#import "darksword.h"}g;
    s{#import "\.\./\.\./EagleAdapters/AuraStudio/EagleAuraSignatureFrames\.h"}{#import "EagleAuraSignatureFrames.h"}g;
    s{#import "\.\./\.\./EagleAdapters/AuraStudio/EagleDockSignatureFrames\.h"}{#import "EagleDockSignatureFrames.h"}g;
    s{#include "\.\./\.\./views/new/DockGalleryGlow\.h"}{#include "DockGalleryGlow.h"}g;
    s{#include "\.\./\.\./views/new/EagleDockAuraGeometry\.h"}{#include "EagleDockAuraGeometry.h"}g;
    s{#include "\.\./\.\./views/new/EagleBatteryDirectRenderer\.h"}{#include "EagleBatteryDirectRenderer.h"}g;

    # --- Abrir iOS 27: mapearlo al camino de iOS 26 ---
    # (a) el candidato de efecto 26 ahora acepta tambien major 27 (cualquier minor)
    s{return version\.majorVersion == 26 && version\.minorVersion == 0 &&\s*\n\s*version\.patchVersion >= 0 && version\.patchVersion <= 1;}
     {return (version.majorVersion == 26 && version.minorVersion == 0 && version.patchVersion >= 0 && version.patchVersion <= 1) || version.majorVersion == 27;}s;
    # (b) cada deteccion "ios26Candidate = iosMajor == 26 && ..." incluye el 27
    s{ios26Candidate = iosMajor == 26 &&}{ios26Candidate = (iosMajor == 26 || iosMajor == 27) &&}g;
  ' "$SRC"
} > "$OUT"

echo "== $OUT =="
echo "   lineas: $(wc -l < "$OUT")"
echo "   -- includes de sellado (cabeza) --"; sed -n '1,12p' "$OUT" | sed 's/^/     /'
echo "   -- rutas de import corregidas --"
if grep -qE '#(import|include) "\.\./' "$OUT"; then
  grep -nE '#(import|include) "\.\./' "$OUT" | sed 's/^/     /'
fi
echo "   -- parches iOS 27 aplicados --"
grep -nE 'majorVersion == 27|iosMajor == 26 \|\| iosMajor == 27' "$OUT" | sed 's/^/     /'
