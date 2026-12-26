#!/usr/bin/env python3
"""Exercise Eagle/filled Glow policy and metadata independently of legacy fixtures.

Runs only pure production Swift; never acquires a device session or applies an
appearance. Native vector drawing/readback has its own renderer test.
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
        precondition(eagle.photoAssetName == nil && !eagle.isPhotoTexture)
        precondition(eagle.usesFixedPalette && eagle.fillsIslandBackground)
        precondition(EagleAuraStudioMode.glow.fillsIslandBackground)
        precondition(!EagleAuraStudioMode.glow.usesFixedPalette)
        precondition(EagleAuraStudioMode.pulse.rawValue == 2)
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
        precondition(EagleAuraStudioPreview.signatureCycleDuration == 2.4)
        precondition(EagleAuraStudioPreview.signatureDashPattern == [60, 92])
        precondition(EagleAuraStudioPreview.signatureDashPeriod == 152)
        precondition(EagleAuraStudioPreview.signatureStrokeWidth == 3)
        func close(_ a: Double, _ b: Double) { precondition(abs(a - b) < 1e-9, "\(a) != \(b)") }
        var phases = 0
        for loop in -20...20 {
            for sample in 0..<120 {
                let expected = (Double(sample) + 0.5) / 120
                let time = (Double(loop) + expected) * 2.4
                let phase = EagleAuraStudioPreview.signaturePhase(at: Date(timeIntervalSinceReferenceDate: time))
                close(phase, expected)
                close(Double(EagleAuraStudioPreview.signatureDashPhase(phase: phase)), -152 * expected)
                let triangle = expected < 0.5 ? expected * 2 : 2 - expected * 2
                close(EagleAuraStudioPreview.signatureBodyWhite(phase: phase), 1.0 / 3.0 + triangle / 6)
                close(EagleAuraStudioPreview.signatureStrokeWhite(phase: phase), 1 - triangle / 3)
                phases += 1
            }
        }
        for phase in [0.0, 0.25, 0.5, 0.75, 1.0, -0.25, 4.25] {
            let remainder = phase.truncatingRemainder(dividingBy: 1)
            let normalized = remainder < 0 ? remainder + 1 : remainder
            let triangle = normalized < 0.5 ? normalized * 2 : 2 - normalized * 2
            close(EagleAuraStudioPreview.signatureBodyWhite(phase: phase), 1.0 / 3.0 + triangle / 6)
            close(EagleAuraStudioPreview.signatureStrokeWhite(phase: phase), 1 - triangle / 3)
            close(Double(EagleAuraStudioPreview.signatureDashPhase(phase: phase)), -152 * normalized)
        }
        for time in [-Double.greatestFiniteMagnitude, -1e12, -1, -Double.leastNonzeroMagnitude, -1e-300, -0.0, 0, 1, 1e12, Double.greatestFiniteMagnitude, .infinity, -.infinity, .nan] {
            let phase = EagleAuraStudioPreview.signaturePhase(at: Date(timeIntervalSinceReferenceDate: time))
            precondition(phase.isFinite && phase >= 0 && phase < 1)
            if !time.isFinite { precondition(phase == 0) }
            let body = EagleAuraStudioPreview.signatureBodyWhite(phase: time)
            let stroke = EagleAuraStudioPreview.signatureStrokeWhite(phase: time)
            let dash = EagleAuraStudioPreview.signatureDashPhase(phase: time)
            precondition(body.isFinite && body >= 1.0 / 3.0 - 1e-12 && body <= 0.5 + 1e-12)
            precondition(stroke.isFinite && stroke >= 2.0 / 3.0 - 1e-12 && stroke <= 1)
            precondition(dash.isFinite && dash > -152 && dash <= 0)
        }
        // Two arbitrarily close times remain distinct: this is a continuous
        // phase, not the removed frame-index or a 30-fps quantization.
        let t = Date(timeIntervalSinceReferenceDate: 0.1)
        let u = Date(timeIntervalSinceReferenceDate: 0.100001)
        let delta = EagleAuraStudioPreview.signaturePhase(at: u) - EagleAuraStudioPreview.signaturePhase(at: t)
        close(delta, 0.000001 / 2.4)
        precondition(delta > 0)
        let detached = await Task.detached {
            (0..<120).map { EagleAuraStudioPreview.signaturePhase(at: Date(timeIntervalSinceReferenceDate: Double($0) / 120 * 2.4)) }
        }.value
        precondition(detached.count == 120 && detached.allSatisfy { $0.isFinite && (0..<1).contains($0) })
        print("PASS: \(phases) continuous vector phases across 41 loops; native-matched grayscale/dash goldens, no quantization, nonfinite inputs and detached phase selection")
        print("PASS: \(cases) Eagle/Glow policy normalization cases; independent raw IDs, filled flags, monochrome vector palette, EN/ES labels and legacy active Pulse metadata")
    }
}
'''
def verify_preview_lifecycle(source):
    import re
    match = re.search(r"if selectedTarget == \.island[,\s&]+mode\(for: \.island\) == \.eagle", source)
    assert match, "Eagle needs its own vector branch"
    end = source.index("// 60 fps while the preview animates", match.start())
    branch = source[match.start():end]
    reduce = branch[branch.index("if reduceMotion {"):branch.index("} else {")]
    assert "signatureCapsule" in reduce and "phase: 0" in reduce and "TimelineView" not in reduce
    assert "minimumInterval: 1.0 / 60.0" in branch
    assert "paused: scenePhase != .active || !eaglePreviewVisible" in branch
    assert ".onAppear { eaglePreviewVisible = true }" in branch
    assert ".onDisappear { eaglePreviewVisible = false }" in branch
    assert "signaturePhase(at: context.date)" in branch
    assert "hueRotation" not in branch and "auraSpectrumPhase" not in branch
    assert "Image(" not in branch and "UIImage" not in branch and "signatureFrame" not in branch
    # The physical pill and camera stay black under every style: once in the
    # Eagle branch and once, without any mode condition, in the shared one.
    assert source.count("EagleIslandCutouts(capsule: islandPreviewSize)") == 2
    assert "if islandMode == .tint || islandMode == .rainbow {" not in source
    styles = (ROOT / 'EagleSources/EagleAdapters/AuraStudio/EagleAuraStudioPreviewStyles.swift').read_text()
    start = styles.index("func signatureCapsule(")
    vector = styles[start:]
    assert "Capsule()" in vector and "StrokeStyle(" in vector
    assert "signatureDashPattern" in vector and "signatureDashPhase(phase:" in vector
    assert "signatureBodyWhite(phase:" in vector and "signatureStrokeWhite(phase:" in vector
    assert "Image(" not in vector and "UIImage" not in vector


screen = (ROOT / 'EagleSources/views/new/AuraStudioView.swift').read_text()
verify_preview_lifecycle(screen)
for before, after in (
    ("paused: scenePhase != .active || !eaglePreviewVisible", "paused: false"),
    (".onDisappear { eaglePreviewVisible = false }", ".onDisappear { eaglePreviewVisible = true }"),
    ("if reduceMotion {", "if false {"),
    ("signaturePhase(at: context.date)", "signaturePhase(at: Date())"),
):
    assert screen.count(before) == 1
    try:
        verify_preview_lifecycle(screen.replace(before, after))
    except (AssertionError, ValueError):
        pass
    else:
        raise AssertionError('Accepted preview lifecycle mutation: ' + before)
assert 'signatureAssetName' not in (CORE / 'EagleAuraStudioMode.swift').read_text()
assert all(name not in (CORE / 'EagleAuraStudioPreview.swift').read_text() for name in
           ('signatureFrameCount', 'signatureFramesPerSecond', 'signatureFrameIndex', 'signatureAssetName'))
print('PASS: Eagle vector-only drawing, Reduce Motion static phase, active/visible gating and 4 rejected lifecycle mutations')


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
