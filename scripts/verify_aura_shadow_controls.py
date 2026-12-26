#!/usr/bin/env python3
"""Check scoped Aura opacity and captured UI arguments, without system access."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RC = (ROOT / 'EagleSources/kexploit/pe/rc.m').read_text()
VIEW = (ROOT / 'EagleSources/views/new/AuraStudioView.swift').read_text()
ACCESS = (ROOT / 'EagleSources/EagleAdapters/Access/EagleAuraStudioAccess.swift').read_text()


def block(source, marker):
    start = source.index(marker)
    cursor = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == '{') - (source[cursor] == '}')
        cursor += 1
    return source[start:cursor]


def verify_wiring():
    run = block(VIEW, 'private func runAuraOperation(')
    capture = 'let requestedShadowPercent = EagleAuraShadowIntensity.percent(shadowUnit(for: operationTarget))'
    assert run.index(capture) < run.index('operationUI.begin(') < run.index('DispatchQueue.global(')
    assert 'shadowPercent: requestedShadowPercent' in run
    assert run.count('if value > 0 { activeIslandShadowPercent = Int(requestedShadowPercent) }') == 1
    assert run.count('if value > 0 { activeDockShadowPercent = Int(requestedShadowPercent) }') == 1
    consumption = run[run.index('EagleAuraStudioResultConsumption('):]
    assert 'activeIslandShadowPercent = ' in consumption and 'activeDockShadowPercent = ' in consumption
    assert ACCESS.index('eagle_configure_aura_shadow_intensity(positionSurface, shadowPercent)') < ACCESS.index('return eagle_set_aura_studio(')
    assert 'defer { eagle_configure_aura_shadow_intensity(positionSurface, 100) }' in ACCESS
    binding = block(VIEW, 'private var shadowIntensityBinding:')
    assert 'eagle_set_' not in binding and 'eagle_configure_' not in binding
    assert 'islandShadowIntensity = unit' in binding and 'dockShadowIntensity = unit' in binding
    appearance = block(VIEW, 'private var appearanceCard:')
    assert appearance.count('Slider(value: shadowIntensityBinding') == 1
    assert 'EagleAuraShadowIntensity.percent(shadowUnit(for: target))' in block(VIEW, 'private func draftMatchesActive(')
    native = block(RC, 'static bool eagle_install_island_decoration(')
    assert 'eagle_aura_shadow_opacity(1,' in native
    assert 'float expected = eagle_is_island_gallery_mode(mode)' in native
    assert 'expected == 0 ? actual == 0' in native
    assert 'gEagleIslandGalleryShadowIntensity / 100.0f' in native
    core = (ROOT / 'EagleSources/EagleCore/AuraStudio/EagleAuraStudioResultConsumption.swift').read_text()
    assert core.index('hasExactAppliedSurface(') < core.index('writeStored(.islandMode, mode)')


MAIN = r'''
#include <assert.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
typedef double CGFloat;
#define MAX(a,b) ((a)>(b)?(a):(b))
#define MIN(a,b) ((a)<(b)?(a):(b))
PRODUCTION
static void *worker(void *unused) {
    (void)unused;
    for(int surface=0;surface<4;surface++)assert(eagle_aura_shadow_opacity(surface,.85)==.85);
    eagle_configure_aura_shadow_intensity(0,37);
    assert(fabs(eagle_aura_shadow_opacity(0,.85)-.3145)<1e-12);
    return NULL;
}
int main(void) {
    const double bases[]={0,.1,.85,.98,1};
    int cases=0;
    for(int surface=0;surface<4;surface++) {
        for(int percent=-2;percent<=102;percent++) {
            eagle_configure_aura_shadow_intensity(surface,percent);
            int bounded=MAX(0,MIN(100,percent));
            for(unsigned index=0;index<5;index++) {
                assert(fabs(eagle_aura_shadow_opacity(surface,bases[index])-bases[index]*bounded/100)<1e-12);
                if(bounded==0)assert(eagle_aura_shadow_opacity(surface,bases[index])==0);
                cases++;
            }
        }
        eagle_configure_aura_shadow_intensity(surface,100);
    }
    eagle_configure_aura_shadow_intensity(0,0);
    assert(eagle_aura_shadow_opacity(1,.85)==.85);
    pthread_t thread;assert(pthread_create(&thread,NULL,worker,NULL)==0);
    assert(pthread_join(thread,NULL)==0);
    assert(eagle_aura_shadow_opacity(0,.85)==0);
    eagle_configure_aura_shadow_intensity(0,100);
    eagle_configure_aura_shadow_intensity(1,INT_MIN);assert(eagle_aura_shadow_opacity(1,1)==0);
    eagle_configure_aura_shadow_intensity(1,INT_MAX);assert(eagle_aura_shadow_opacity(1,1)==1);
    eagle_configure_aura_shadow_intensity(-1,0);eagle_configure_aura_shadow_intensity(4,0);
    assert(eagle_aura_shadow_opacity(-1,.85)==.85 && eagle_aura_shadow_opacity(4,.85)==.85);
    printf("PASS: %d production opacity cases;0 exact;100 legacy parity;surface/thread isolation;bounded inputs;reset\n",cases);
}
'''


def main():
    verify_wiring()
    storage = re.search(r'static __thread int gEagleAuraShadowIntensity\[4\] = .*?;', RC).group()
    production = storage + '\n' + block(RC, 'void eagle_configure_aura_shadow_intensity(') + '\n' + block(RC, 'static CGFloat eagle_aura_shadow_opacity(')
    with tempfile.TemporaryDirectory(prefix='eagle-aura-shadow-') as directory:
        source = Path(directory) / 'Fixture.c'
        source.write_text(MAIN.replace('PRODUCTION', production))
        for optimization in ('-O0', '-O2'):
            binary = Path(directory) / optimization[1:]
            subprocess.run(['xcrun', 'clang', optimization, '-Wall', '-Wextra', '-Werror', str(source), '-pthread', '-o', str(binary)], check=True, timeout=30)
            subprocess.run([str(binary)], check=True, timeout=10)
    print('PASS: per-surface draft slider;immutable worker snapshot;scoped native argument;verified receipt commit;Gallery separation')


if __name__ == '__main__':
    main()
