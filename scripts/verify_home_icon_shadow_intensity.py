#!/usr/bin/env python3
"""Check local icon slider migration, captured arguments and ordinary native shadow opacity."""
from pathlib import Path
import subprocess
import tempfile
from hashlib import sha256

from verify_eagle_dock_apply_flow import declaration

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / 'EagleSources/EagleCore/AuraStudio/EagleAuraShadowIntensity.swift'
VIEW = (ROOT / 'EagleSources/views/new/HomeIconNeonView.swift').read_text()
ADAPTER = (ROOT / 'EagleSources/EagleAdapters/Access/EagleHomeAppearanceAccess.swift').read_text()
NATIVE = (ROOT / 'EagleSources/kexploit/pe/rc.m').read_text()


def function(source, marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth, cursor = 1, opening + 1
    while depth:
        depth += (source[cursor] == '{') - (source[cursor] == '}')
        cursor += 1
    return source[start:cursor]


def verify_wiring():
    assert '@MainActor\nstruct HomeIconNeonView: View {' in VIEW
    assert 'var onOperationChange: ((Bool) -> Void)? = nil' in VIEW
    observer = declaration(VIEW, '.onChange(of: isApplying)')
    assert observer == '''.onChange(of: isApplying) { value in
            onOperationChange?(value)
        }'''
    assert VIEW.count('onOperationChange?(') == 1, 'Only actual operation changes may report completion'
    assert 'HomeIconNeonIntensity' not in VIEW
    assert 'selection: $selectedIntensityRaw' not in VIEW
    assert VIEW.count('Slider(value: shadowIntensityBinding, in: 0...1, step: 0.01)') == 1
    assert declaration(VIEW, 'private var compactControls:').count('shadowIntensitySlider') == 1
    assert declaration(VIEW, 'private var intensityCard:').count('shadowIntensitySlider') == 1
    assert 'run(intensity: 2)' in declaration(VIEW, 'private var applyButton:')
    assert 'run(intensity: 0)' in declaration(VIEW, 'private var removeButton:')
    binding = declaration(VIEW, 'private var shadowIntensityBinding:')
    assert 'selectedShadowIntensityRaw = EagleAuraShadowIntensity.unit($0)' in binding
    assert all(token not in binding for token in ('applyIconNeon', 'access.', 'session.', 'active'))
    for marker in ('private var compactPreview:', 'private var previewCard:'):
        preview = declaration(VIEW, marker)
        assert 'selectedDisplayColor.opacity(selectedShadowIntensity)' in preview
        assert 'selectedIntensityRaw' not in preview
        assert 'applyIconNeon' not in preview
    run = declaration(VIEW, 'private func run(intensity:')
    assert run.index('        isApplying = true') < run.index('access.prepareFreshSession')
    capture = run.index('let operationShadowPercent = EagleAuraShadowIntensity.percent(selectedShadowIntensity)')
    assert capture < run.index('access.prepareFreshSession')
    assert 'let removing = intensity == 0' in run
    assert 'shadowPercent: removing ? nil : operationShadowPercent' in run
    assert run.index('activeShadowPercent = Int(operationShadowPercent)') > run.rindex('if result > 0 {')
    migration = declaration(VIEW, 'private func migrateShadowIntensity()')
    assert 'active' not in migration and 'selectedIntensityRaw =' not in migration
    # The original transaction is pinned: only signature, log/argument validation
    # and the local shadowOpacity selection may differ from the tested baseline.
    old = subprocess.check_output(['git', 'show', 'ec660681:EagleSources/kexploit/pe/rc.m'], cwd=ROOT, text=True)
    old = function(old, 'int eagle_set_home_icon_neon(')
    new = function(NATIVE, 'static int eagle_home_icon_neon_apply(')
    new = old[:old.index('{')] + new[new.index('{'):]
    new = new.replace('intensity=%d shadowPercent=%d rgb=', 'intensity=%d rgb=')
    new = new.replace('style, palette, intensity, shadowPercent, red, green, blue,', 'style, palette, intensity, red, green, blue,')
    new = new.replace('            shadowPercent < -1 || shadowPercent > 100 ||\n', '')
    new = new.replace('''        char shadowOpacityBuffer[32] = {0};
        const char *shadowOpacity = eagle_home_icon_shadow_opacity(
            style, intensity, shadowPercent, shadowOpacityBuffer);''', '''        const char *shadowOpacity = outline
            ? (intensity == 1 ? "0.54" : (intensity == 2 ? "0.76" : "0.94"))
            : (intensity == 1 ? "0.48" : (intensity == 2 ? "0.72" : "0.92"));''')
    # Approved150: only Outline shape metrics/continuous-curve configuration
    # changed. Keep the rest of the native transaction compared exactly, and
    # pin this complete drawing block; C/Swift geometry and raster parity are
    # exercised separately with the real shared header.
    graphic_start = '        // Style 1 is the already field-verified diffuse glow'
    graphic_end = '        if (!dictionariesReady) return -6;'
    first, last = new.index(graphic_start), new.index(graphic_end)
    graphic = new[first:last]
    assert sha256(graphic.encode()).hexdigest() == "c6f78eb56533824466665f6983d01c93d4dc7cb0522f21204d581717d3309526", 'Unreviewed icon drawing change'
    old_first, old_last = old.index(graphic_start), old.index(graphic_end)
    new = new[:first] + old[old_first:old_last] + new[last:]
    assert new == old, 'Icon transaction changed beyond reviewed shadow/outline drawing'
    assert 'eagle_remote_decimal(proc, shadowOpacity), "shadowOpacity"' in new
    print('PASS: one local slider per editor, native arguments captured before Apply, active values written only on success; original icon transaction retained')


SWIFT = r'''
import Foundation

enum IconStyle: Int { case glow = 1, outline = 2 }
@MainActor final class MigrationHost {
    var selectedShadowIntensityRaw: Double
    var selectedIntensityRaw: Int
    var selectedStyle: IconStyle
    var activeIntensityRaw = 3
    var activeShadowPercent = -1
    var activePalette = 7
    var activePageCount = 2
    init(_ stored: Double, _ preset: Int, _ style: IconStyle) {
        selectedShadowIntensityRaw = stored; selectedIntensityRaw = preset; selectedStyle = style
    }
    var activeSnapshot: [Int] { [activeIntensityRaw, activeShadowPercent, activePalette, activePageCount] }
    SELECTED
    MIGRATE
}
final class RemoteCall: @unchecked Sendable {}
nonisolated(unsafe) var nativeCalls: [[Int32]] = []
func eagle_set_home_icon_neon(_ process: RemoteCall, _ style: Int32, _ palette: Int32,
    _ intensity: Int32, _ red: Int32, _ green: Int32, _ blue: Int32) -> Int32 {
    nativeCalls.append([0, style, palette, intensity, red, green, blue]); return 17
}
func eagle_set_home_icon_neon_with_shadow(_ process: RemoteCall, _ style: Int32, _ palette: Int32,
    _ percent: Int32, _ red: Int32, _ green: Int32, _ blue: Int32) -> Int32 {
    nativeCalls.append([1, style, palette, percent, red, green, blue]); return 18
}
struct Session {
    let process = RemoteCall()
    APPLY
}
@main struct Verify {
    @MainActor static func main() {
        func close(_ a: Double, _ b: Double) { precondition(abs(a - b) < 1e-12) }
        for index in -1000...2000 {
            let value = Double(index) / 1000
            let expected = min(1, max(0, value))
            close(EagleAuraShadowIntensity.unit(value), expected)
            precondition(EagleAuraShadowIntensity.percent(value) == Int32((expected * 100).rounded()))
        }
        for value in [Double.nan, .infinity, -.infinity] {
            close(EagleAuraShadowIntensity.unit(value), 1)
            close(EagleAuraShadowIntensity.unit(value, fallback: 0.42), 0.42)
            close(EagleAuraShadowIntensity.unit(value, fallback: -.infinity), 1)
            precondition(EagleAuraShadowIntensity.percent(value) == 100)
        }
        let legacy: [[Double]] = [[0.48,0.72,0.92], [0.54,0.76,0.94]]
        var migrations = 0
        for style in [IconStyle.glow, .outline] {
            for preset in [Int.min, -1, 0, 1, 2, 3, 4, Int.max] {
                let expected = legacy[style.rawValue - 1][(1...3).contains(preset) ? preset - 1 : 1]
                close(EagleAuraShadowIntensity.legacyIconUnit(preset: preset, style: style.rawValue), expected)
                for stored in [-1, Double.nan, .infinity, -.infinity, 0, 0.25, 1, 2] {
                    let host = MigrationHost(stored, preset, style)
                    let active = host.activeSnapshot
                    let unit = stored.isFinite && stored >= 0 ? min(1, stored) : expected
                    close(host.selectedShadowIntensity, unit)
                    host.migrateShadowIntensity(); host.migrateShadowIntensity()
                    close(host.selectedShadowIntensityRaw, unit)
                    precondition(host.selectedIntensityRaw == preset && host.activeSnapshot == active)
                    host.selectedStyle = style == .glow ? .outline : .glow
                    host.migrateShadowIntensity()
                    close(host.selectedShadowIntensityRaw, unit)
                    precondition(host.activeSnapshot == active)
                    migrations += 1
                }
            }
        }
        let session = Session()
        for percent in Int32(0)...100 {
            nativeCalls = []
            precondition(session.applyIconNeon(style: 2, palette: 7, intensity: 2,
                red: 11, green: 22, blue: 33, shadowPercent: percent) == 18)
            precondition(nativeCalls == [[1,2,7,percent,11,22,33]])
            nativeCalls = []
            precondition(session.applyIconNeon(style: 2, palette: 0, intensity: 0,
                red: 11, green: 22, blue: 33, shadowPercent: percent) == 17)
            precondition(nativeCalls == [[0,2,0,0,11,22,33]])
        }
        nativeCalls = []
        precondition(session.applyIconNeon(style: 1, palette: 1, intensity: 3,
            red: 11, green: 22, blue: 33) == 17)
        precondition(nativeCalls == [[0,1,1,3,11,22,33]])
        print("PASS: 3001 slider values, finite fallbacks, \(migrations) migrations preserve active profiles, 0…100 Apply arguments and independent legacy Remove")
    }
}
'''

C_PREFIX = r'''
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef void RemoteCall;
static int callCount=0,capturedIntensity=0,capturedPercent=0;
static int eagle_home_icon_neon_apply(RemoteCall *proc,int style,int palette,int intensity,
    int red,int green,int blue,int percent) {
    (void)proc;(void)style;(void)palette;(void)red;(void)green;(void)blue;
    callCount++;capturedIntensity=intensity;capturedPercent=percent;return 71;
}
'''
C_MAIN = r'''
int main(void) {
    const double legacy[2][3]={{.48,.72,.92},{.54,.76,.94}};
    char buffer[32]={0};
    for(int style=1;style<=2;style++) {
        for(int preset=1;preset<=3;preset++) {
            double opacity=atof(eagle_home_icon_shadow_opacity(style,preset,-1,buffer));
            assert(fabs(opacity-legacy[style-1][preset-1])<1e-9);
        }
        for(int percent=0;percent<=100;percent++) {
            double opacity=atof(eagle_home_icon_shadow_opacity(style,2,percent,buffer));
            assert(fabs(opacity-percent/100.0)<1e-9);
            assert(eagle_set_home_icon_neon_with_shadow(NULL,style,7,percent,1,2,3)==71);
            assert(capturedIntensity==2 && capturedPercent==percent);
        }
    }
    int before=callCount;
    assert(eagle_set_home_icon_neon_with_shadow(NULL,1,7,-1,1,2,3)==-3);
    assert(eagle_set_home_icon_neon_with_shadow(NULL,1,7,101,1,2,3)==-3);
    assert(callCount==before);
    assert(eagle_set_home_icon_neon(NULL,1,0,0,1,2,3)==71);
    assert(capturedIntensity==0 && capturedPercent==-1);
    assert(eagle_set_home_icon_neon(NULL,2,7,3,1,2,3)==71);
    assert(capturedIntensity==3 && capturedPercent==-1);
    puts("PASS: production native opacity selection 0…100, six legacy preset opacities, fixed Vivid2 Apply, invalid-percent rejection and legacy Remove routing");
}
'''


def main():
    verify_wiring()
    selected = declaration(VIEW, 'private var selectedShadowIntensity:').replace('private ', '', 1)
    migrate = declaration(VIEW, 'private func migrateShadowIntensity()').replace('private ', '', 1)
    apply = declaration(ADAPTER, 'func applyIconNeon(')
    swift = SWIFT.replace('SELECTED', selected).replace('MIGRATE', migrate).replace('APPLY', apply)
    c = C_PREFIX + '\n' + '\n'.join(function(NATIVE, marker) for marker in (
        'static const char *eagle_home_icon_shadow_opacity(',
        'int eagle_set_home_icon_neon(', 'int eagle_set_home_icon_neon_with_shadow(')) + '\n' + C_MAIN
    with tempfile.TemporaryDirectory(prefix='eagle-icon-shadow-') as temporary:
        work = Path(temporary)
        fixture = work / 'Fixture.swift'; fixture.write_text(swift)
        native = work / 'Fixture.c'; native.write_text(c)
        for mode in ('-Onone', '-O'):
            binary = work / ('debug' if mode == '-Onone' else 'release')
            subprocess.run(['xcrun','swiftc','-swift-version','6','-strict-concurrency=complete',
                            '-warnings-as-errors','-parse-as-library',mode,str(CORE),str(fixture),
                            '-o',str(binary)],check=True,timeout=60)
            subprocess.run([str(binary)],check=True,timeout=30)
        for mode in ('-O0', '-O2'):
            binary = work / ('native-debug' if mode == '-O0' else 'native-release')
            subprocess.run(['xcrun','clang','-std=c11','-Wall','-Wextra','-Werror',mode,
                            str(native),'-o',str(binary)],check=True,timeout=30)
            subprocess.run([str(binary)],check=True,timeout=30)

if __name__ == '__main__':
    main()
