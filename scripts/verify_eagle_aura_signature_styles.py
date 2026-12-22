#!/usr/bin/env python3
"""Exercise Eagle/filled Glow policy and metadata independently of legacy fixtures.

Runs only pure production Swift; never acquires a device session or applies an
appearance. Native texture/readback has its own renderer test.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / 'EagleSources/EagleCore/AuraStudio'
FIXTURE = r'''
import Foundation
@main struct VerifySignatureStyles {
    @MainActor static func main() async {
        let raws = [1,2,3,4,8,9,10,11,12,13,14,37]
        precondition(EagleAuraStudioMode.allCases.map(\.rawValue) == raws)
        let eagle = EagleAuraStudioMode.eagle
        precondition(eagle.rawValue == 37 && eagle.id == 37)
        precondition(eagle.signatureAssetName == "EagleAuraSignature")
        precondition(eagle.photoAssetName == nil && !eagle.isPhotoTexture)
        precondition(eagle.usesFixedPalette && eagle.fillsIslandBackground)
        precondition(EagleAuraStudioMode.glow.fillsIslandBackground)
        precondition(!EagleAuraStudioMode.glow.usesFixedPalette)
        precondition(EagleAuraStudioMode.pulse.rawValue == 2)
        precondition(EagleAuraStudioMode.pulse.signatureAssetName == nil)
        for mode in EagleAuraStudioMode.allCases where mode != .eagle {
            precondition(mode.signatureAssetName == nil)
        }
        for spanish in [false, true] {
            let title = eagle.title { spanish ? $1 : $0 }
            precondition(title == "Eagle")
            let summary = eagle.summary { spanish ? $1 : $0 }
            precondition(!summary.isEmpty)
            precondition(EagleAuraStudioMode.glow.title { spanish ? $1 : $0 } == (spanish ? "Brillo" : "Glow"))
            precondition(EagleAuraStudioMode.pulse.title { spanish ? $1 : $0 } == (spanish ? "Pulso" : "Pulse"))
        }
        var cases = 0
        for island in [false, true] {
            for pulse in [false, true] {
                for rainbow in [false, true] {
                    func allows(_ mode: EagleAuraStudioMode) -> Bool {
                        EagleAuraStudioModePolicy.allows(mode, isIsland: island,
                            pulseAllowed: { pulse }, rainbowAllowed: { rainbow })
                    }
                    let offered = EagleAuraStudioMode.allCases.filter(allows)
                    precondition(offered.contains(.eagle) == island)
                    precondition(offered.contains(.pulse) == (!island && pulse))
                    precondition(offered.contains(.rainbow) == (island && rainbow))
                    precondition(offered.contains(.glow))
                    for raw in [Int.min, Int.max] + Array(-64...128) {
                        let actual = EagleAuraStudioModePolicy.normalizedMode(rawValue: raw, allows: allows)
                        let stored = EagleAuraStudioMode(rawValue: raw) ?? .glow
                        let expected: EagleAuraStudioMode = stored == .pulse && island ? .eagle : (allows(stored) ? stored : .glow)
                        precondition(actual == expected)
                        cases += 1
                    }
                }
            }
        }
        // Normalizing a draft must not relabel an old active profile.
        let activeRaw = 2
        precondition(EagleAuraStudioMode(rawValue: activeRaw) == .pulse)
        var clocks = 0
        let hue = EagleAuraStudioPreview.spectrumHue(for: .eagle, now: {
            clocks += 1; return Date()
        })
        precondition(hue == 0 && clocks == 0, "Eagle frames must not use the Rainbow hue clock")
        precondition(EagleAuraStudioPreview.signatureFrameCount == 48)
        precondition(EagleAuraStudioPreview.signatureFramesPerSecond == 30)
        var frames = 0
        for loop in -12...12 {
            for index in 0..<48 {
                let time = Double(loop) * 1.6 + (Double(index) + 0.5) / 30.0
                let frame = EagleAuraStudioPreview.signatureFrameIndex(at: Date(timeIntervalSinceReferenceDate: time))
                precondition(frame == index)
                let name = EagleAuraStudioPreview.signatureAssetName(forFrame: frame)
                precondition(name == (index == 0 ? "EagleAuraSignature" : String(format: "EagleAuraSignature%02d", index)))
                frames += 1
            }
        }
        for time in [-Double.greatestFiniteMagnitude, -1e12, -1, -0.0, 0, 1, 1e12, Double.greatestFiniteMagnitude, .infinity, -.infinity, .nan] {
            let frame = EagleAuraStudioPreview.signatureFrameIndex(at: Date(timeIntervalSinceReferenceDate: time))
            precondition((0..<48).contains(frame))
            if !time.isFinite { precondition(frame == 0) }
        }
        for index in [Int.min, -1, 48, Int.max] {
            precondition(EagleAuraStudioPreview.signatureAssetName(forFrame: index) == "EagleAuraSignature")
        }
        let detached = await Task.detached {
            (0..<48).map { EagleAuraStudioPreview.signatureFrameIndex(at: Date(timeIntervalSinceReferenceDate: (Double($0) + 0.5) / 30)) }
        }.value
        precondition(detached == Array(0..<48))
        print("PASS: \(frames) bounded neon frames across 25 loops, 48 unique asset names, invalid indices/nonfinite dates and detached frame selection")
        print("PASS: \(cases) Eagle/Glow policy normalization cases; independent raw IDs, filled flags, monochrome palette, assets, EN/ES labels and legacy active Pulse metadata")
    }
}
'''
def verify_preview_lifecycle(source):
    begin = source.index("if selectedTarget == .island,\n                       let signatureAssetName")
    end = source.index("// 60 fps while the preview animates", begin)
    branch = source[begin:end]
    reduce = branch[branch.index("if reduceMotion {"):branch.index("} else {")]
    assert "Image(signatureAssetName)" in reduce and "TimelineView" not in reduce
    assert "minimumInterval: 1.0 / EagleAuraStudioPreview.signatureFramesPerSecond" in branch
    assert "paused: scenePhase != .active || !eaglePreviewVisible" in branch
    assert ".onAppear { eaglePreviewVisible = true }" in branch
    assert ".onDisappear { eaglePreviewVisible = false }" in branch
    assert "signatureFrameIndex(at: context.date)" in branch
    assert "Image(EagleAuraStudioPreview.signatureAssetName(forFrame: frame))" in branch
    assert "hueRotation" not in branch and "auraSpectrumPhase" not in branch
    assert ".frame(width: islandPreviewSize.width, height: islandPreviewSize.height)" in branch
    assert "if islandMode == .tint || islandMode == .rainbow {" in source


screen = (ROOT / 'EagleSources/views/new/AuraStudioView.swift').read_text()
verify_preview_lifecycle(screen)
for before, after in (
    ("paused: scenePhase != .active || !eaglePreviewVisible", "paused: false"),
    (".onDisappear { eaglePreviewVisible = false }", ".onDisappear { eaglePreviewVisible = true }"),
    ("if reduceMotion {", "if false {"),
    ("signatureFrameIndex(at: context.date)", "signatureFrameIndex(at: Date())"),
):
    assert screen.count(before) == 1
    try:
        verify_preview_lifecycle(screen.replace(before, after))
    except (AssertionError, ValueError):
        pass
    else:
        raise AssertionError('Accepted preview lifecycle mutation: ' + before)
print('PASS: Eagle-only frame clock, Reduce Motion poster, active/visible gating and 4 rejected lifecycle mutations')


with tempfile.TemporaryDirectory(prefix='eagle-signature-policy-') as temporary:
    source = Path(temporary) / 'Fixture.swift'
    source.write_text(FIXTURE)
    for optimization in ('-Onone', '-O'):
        binary = Path(temporary) / ('debug' if optimization == '-Onone' else 'release')
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '6', '-strict-concurrency=complete',
                        '-warnings-as-errors', '-parse-as-library', optimization,
                        *[str(CORE / f'EagleAuraStudio{name}.swift') for name in ('Mode','ModePolicy','Preview')],
                        str(source), '-o', str(binary)], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)
