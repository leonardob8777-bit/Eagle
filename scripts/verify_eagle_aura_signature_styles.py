#!/usr/bin/env python3
"""Exercise Aura metadata, Island orbital preview and Dock fill colors without a device session."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / 'EagleSources/EagleCore/AuraStudio'
FIXTURE = r'''
import Foundation
@main struct VerifySignatureStyles {
    @MainActor static func main() async {
        let raws = [1,2,3,4,8,9,10,11,12,13,14,37,38,39,40]
        precondition(EagleAuraStudioMode.allCases.map(\.rawValue) == raws)
        let eagle = EagleAuraStudioMode.eagle
        precondition(eagle.rawValue == 37 && eagle.id == 37)
        precondition(eagle.photoAssetName == nil && !eagle.isPhotoTexture)
        precondition(eagle.usesFixedPalette && eagle.fillsIslandBackground && !eagle.fillsDockBackground)
        precondition(EagleAuraStudioMode.eagleDock.rawValue == 40)
        precondition(EagleAuraStudioMode.eagleDock.modeForCustomColor == .solidGlow)
        precondition(EagleAuraStudioMode.solidGlow.rawValue == 38)
        precondition(EagleAuraStudioMode.solidRainbow.rawValue == 39)
        precondition(EagleAuraStudioMode.solidGlow.fillsDockBackground && !EagleAuraStudioMode.solidGlow.usesFixedPalette)
        precondition(EagleAuraStudioMode.solidRainbow.fillsDockBackground && EagleAuraStudioMode.solidRainbow.usesFixedPalette)
        precondition(EagleAuraStudioMode.solidRainbow.modeForCustomColor == .solidGlow)
        for mode in EagleAuraStudioMode.allCases {
            precondition(mode.fillsDockBackground == [38, 39, 40].contains(mode.rawValue))
            precondition(mode.isRainbowPalette == [4, 39].contains(mode.rawValue))
            precondition(mode.usesFixedPalette == ([4,37,39,40].contains(mode.rawValue) || (8...14).contains(mode.rawValue)))
        }
        precondition(EagleAuraStudioMode.glow.fillsIslandBackground && !EagleAuraStudioMode.glow.fillsDockBackground)
        precondition(EagleAuraStudioMode.pulse.rawValue == 2)
        for spanish in [false, true] {
            precondition(eagle.title { spanish ? $1 : $0 } == "Eagle")
            precondition(!eagle.summary { spanish ? $1 : $0 }.isEmpty)
            precondition(EagleAuraStudioMode.solidGlow.title { spanish ? $1 : $0 } == (spanish ? "Completo" : "Solid"))
            precondition(EagleAuraStudioMode.solidRainbow.title { spanish ? $1 : $0 } == (spanish ? "Arcoíris" : "Rainbow"))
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
                    precondition(offered.contains(.solidGlow) == !island)
                    precondition(offered.contains(.eagleDock) == !island)
                    precondition(offered.contains(.solidRainbow) == (!island && rainbow))
                    precondition(!offered.contains(.pulse))
                    precondition(offered.contains(.rainbow) == (island && rainbow))
                    precondition(offered.contains(.glow))
                    for raw in [Int.min, Int.max] + Array(-64...128) {
                        let actual = EagleAuraStudioModePolicy.normalizedMode(rawValue: raw, allows: allows)
                        let expected: Int
                        switch raw {
                        case 1: expected = 1
                        case 2: expected = island ? 37 : 1
                        case 4: expected = island && rainbow ? 4 : 1
                        case 37: expected = island ? 37 : 1
                        case 38, 40: expected = island ? 1 : raw
                        case 39: expected = !island && rainbow ? 39 : 1
                        default: expected = 1
                        }
                        precondition(actual.rawValue == expected)
                        cases += 1
                    }
                }
            }
        }
        // Normalizing editable drafts must not relabel saved active profiles.
        precondition(EagleAuraStudioMode(rawValue: 2) == .pulse)
        precondition(EagleAuraStudioMode(rawValue: 4) == .rainbow)
        for pulseEnabled in [false, true] {
            var islandDraft = 2
            var dockDraft = 2
            var selectedTarget = EagleAuraStudioTarget.dock
            var writes: [String] = []
            var pulseGateReads = 0
            let active = (islandMode: 2, dockMode: 2, flags: UInt32(33))
            func allows(_ mode: EagleAuraStudioMode, _ target: EagleAuraStudioTarget) -> Bool {
                EagleAuraStudioModePolicy.allows(mode, isIsland: target == .island,
                    pulseAllowed: { pulseGateReads += 1; return pulseEnabled },
                    rainbowAllowed: { true })
            }
            let draft = EagleAuraStudioDraftModes(
                islandTarget: EagleAuraStudioTarget.island, dockTarget: .dock,
                readTarget: { selectedTarget },
                readIsland: { islandDraft },
                writeIsland: { islandDraft = $0; writes.append("island:\($0)") },
                readDock: { dockDraft },
                writeDock: { dockDraft = $0; writes.append("dock:\($0)") },
                normalize: { raw, target in
                    EagleAuraStudioModePolicy.normalizedMode(rawValue: raw,
                        allows: { allows($0, target) })
                },
                allows: allows
            )
            let profile = EagleAuraStudioProfileState(
                readActiveFlags: { active.flags },
                flag: { (target: EagleAuraStudioTarget) in target == .island ? 1 : 32 },
                readActiveMode: { $0 == .island ? active.islandMode : active.dockMode },
                mode: { draft.mode(for: $0) },
                readDraftRGB: { _ in (10, 20, 30) },
                readActiveRGB: { _ in (10, 20, 30) }
            )
            precondition(draft.selectedMode == .glow && dockDraft == 2 && writes.isEmpty)
            precondition(draft.availableModes.map(\.rawValue) == [1, 38, 39, 40])
            draft.normalizeDraftModesForPolicy()
            draft.normalizeDraftModesForPolicy()
            precondition(islandDraft == 37 && dockDraft == 1)
            precondition(writes == ["island:37", "dock:1"])
            for target in EagleAuraStudioTarget.allCases {
                selectedTarget = target
                precondition(!draft.availableModes.contains(.pulse))
                draft.selectedMode = .pulse
                precondition(profile.isTargetActive(target))
                precondition(profile.activeMode(for: target) == .pulse)
                precondition(!profile.draftMatchesActive(target))
            }
            precondition(writes == ["island:37", "dock:1"] && pulseGateReads == 0)
            // Restore is a mode0 operation scoped to the existing active flag;
            // it does not need editor eligibility for legacy mode2.
            let restore = EagleAuraStudioOperation.remove
            precondition(restore.isRemoving && restore.nativeMode == 0)
            let restoreSteps = EagleAuraStudioOperation.steps(for: active.flags & 32,
                islandFlag: 1, dockFlag: 32)
            precondition(restoreSteps.map(\.flag) == [32])
        }
        var clocks = 0
        let hue = EagleAuraStudioPreview.spectrumHue(for: .eagle, now: { clocks += 1; return Date() })
        precondition(hue == 0 && clocks == 0)
        precondition(EagleAuraStudioPreview.signatureCycleDuration == 2.4)
        precondition(EagleAuraStudioPreview.signatureFrameCount == 48)
        precondition(EagleAuraStudioPreview.signatureFramesPerSecond == 20)
        func close(_ a: Double, _ b: Double) { precondition(abs(a - b) < 1e-9, "\(a) != \(b)") }
        var phases = 0
        for loop in -20...20 {
            for index in 0..<48 {
                let expected = (Double(index) + 0.5) / 48
                let time = (Double(loop) + expected) * 2.4
                let phase = EagleAuraStudioPreview.signaturePhase(at: Date(timeIntervalSinceReferenceDate: time))
                close(phase, expected)
                precondition(EagleAuraStudioPreview.signatureFrameIndex(phase: phase) == index)
                phases += 1
            }
        }
        for value in [-Double.greatestFiniteMagnitude, -1e12, -1, -Double.leastNonzeroMagnitude, -0.0, 0, 1, 1e12, Double.greatestFiniteMagnitude, .infinity, -.infinity, .nan] {
            let phase = EagleAuraStudioPreview.signaturePhase(at: Date(timeIntervalSinceReferenceDate: value))
            precondition(phase.isFinite && phase >= 0 && phase < 1)
            let index = EagleAuraStudioPreview.signatureFrameIndex(phase: value)
            precondition((0..<48).contains(index))
            if !value.isFinite { precondition(phase == 0 && index == 0) }
        }
        precondition(EagleAuraStudioPreview.dockRainbowKeyframeCount == 9)
        precondition(EagleAuraStudioPreview.dockRainbowCycleDuration == 4.8)
        // Palette resolution belongs to UIKit. Distinct injected channels prove
        // interpolation and exact adjacent-keyframe reads without RGB fixtures.
        func keyframe(_ index: Int) -> (red: Double, green: Double, blue: Double) {
            let value = Double(index)
            return (value * value / 64, 1 - value / 8, (value + 2) / 10)
        }
        var colors = 0
        for segment in 0..<8 {
            for fraction in [0.0, 0.25, 0.5, 0.75] {
                let phase = (Double(segment) + fraction) / 8
                var reads: [Int] = []
                let rgb = EagleAuraStudioPreview.dockRainbowColor(phase: phase) { index in
                    reads.append(index)
                    return keyframe(index)
                }
                precondition(reads == [segment, segment + 1])
                let first = keyframe(segment), next = keyframe(segment + 1)
                close(rgb.red, first.red * (1 - fraction) + next.red * fraction)
                close(rgb.green, first.green * (1 - fraction) + next.green * fraction)
                close(rgb.blue, first.blue * (1 - fraction) + next.blue * fraction)
                for loop in -5...5 {
                    let time = (Double(loop) + phase) * 4.8
                    let observed = EagleAuraStudioPreview.dockRainbowPhase(at: Date(timeIntervalSinceReferenceDate: time))
                    let wrappedDistance = min(abs(observed - phase), 1 - abs(observed - phase))
                    precondition(wrappedDistance < 1e-10)
                }
                colors += 1
            }
        }
        for value in [Double.infinity, -.infinity, .nan] {
            var reads: [Int] = []
            let rgb = EagleAuraStudioPreview.dockRainbowColor(phase: value) { index in
                reads.append(index)
                return keyframe(index)
            }
            precondition(reads == [0, 1])
            close(rgb.red, keyframe(0).red); close(rgb.green, keyframe(0).green); close(rgb.blue, keyframe(0).blue)
            precondition(EagleAuraStudioPreview.dockRainbowPhase(at: Date(timeIntervalSinceReferenceDate: value)) == 0)
        }
        let detached = await Task.detached {
            (0..<48).map { EagleAuraStudioPreview.signatureFrameIndex(phase: (Double($0) + 0.5) / 48) }
        }.value
        precondition(detached == Array(0..<48))
        print("PASS: \(phases) orbital frame selections across41loops,48frames/2.4seconds, detached parity and nonfinite inputs")
        print("PASS: \(cases) target/channel normalization cases, preserved rawIDs/activePulse/Rainbow, Dock38/39 labels/fill/color-selection semantics")
        print("PASS: legacy Pulse drafts migrate to IslandEagle/DockGlow exactly once; Pulse selection blocked, active mode2 and scoped Restore retained regardless of feature gate")
        print("PASS: \(colors) injected Dock palette interpolations/adjacent reads,4.8second wrapping and fixed palette metadata")
    }
}
'''

def verify_preview_lifecycle(source):
    import re
    match = re.search(r"if selectedTarget == \.island[,\s&]+mode\(for: \.island\) == \.eagle", source)
    assert match, 'Eagle needs its own orbital preview branch'
    end = source.index('// 60 fps while the preview animates', match.start())
    branch = source[match.start():end]
    reduce = branch[branch.index('if reduceMotion {'):branch.index('} else {')]
    assert 'signatureCapsule' in reduce and 'phase: 0' in reduce and 'TimelineView' not in reduce
    assert 'minimumInterval: 1.0 / 20.0' in branch
    assert 'paused: scenePhase != .active || !eaglePreviewVisible' in branch
    assert '.onAppear { eaglePreviewVisible = true }' in branch
    assert '.onDisappear { eaglePreviewVisible = false }' in branch
    assert 'signaturePhase(at: context.date)' in branch
    assert 'hueRotation' not in branch and 'auraSpectrumPhase' not in branch
    assert 'minimumInterval: selectedMode == .eagleDock ? 1.0 / 20.0 : 1.0 / 60.0' in source
    assert '(selectedMode == .eagleDock && (scenePhase != .active || !eaglePreviewVisible))' in source
    assert 'phase: reduceMotion ? 0 : EagleAuraStudioPreview.signaturePhase(at: now)' in source
    assert 'previewStyles.dockSignature(' in source
    assert source.count('EagleIslandCutouts(capsule: islandPreviewSize)') == 2
    styles = (ROOT / 'EagleSources/EagleAdapters/AuraStudio/EagleAuraStudioPreviewStyles.swift').read_text()
    start = styles.index('func signatureCapsule(')
    capsule = styles[start:styles.index('func dockSignature(', start)]
    assert 'EagleAuraSignatureFrameAtPhase(phase)' in capsule
    assert 'Image(uiImage: frame)' in capsule
    assert '.shadow(color: .black.opacity(0.85 * EagleAuraShadowIntensity.unit(shadowUnit)), radius: 14 * scale)' in capsule
    assert all(token not in capsule for token in ('dash', 'StrokeStyle(', 'Path(', 'CAShapeLayer', 'signatureBodyWhite'))

screen = (ROOT / 'EagleSources/views/new/AuraStudioView.swift').read_text()
verify_preview_lifecycle(screen)
for before, after in (
    ('paused: scenePhase != .active || !eaglePreviewVisible', 'paused: false'),
    ('.onDisappear { eaglePreviewVisible = false }', '.onDisappear { eaglePreviewVisible = true }'),
    ('if reduceMotion {', 'if false {'),
    ('signaturePhase(at: context.date)', 'signaturePhase(at: Date())'),
    ('minimumInterval: selectedMode == .eagleDock ? 1.0 / 20.0 : 1.0 / 60.0', 'minimumInterval: 1.0 / 60.0'),
    ('(selectedMode == .eagleDock && (scenePhase != .active || !eaglePreviewVisible))', 'false'),
    ('phase: reduceMotion ? 0 : EagleAuraStudioPreview.signaturePhase(at: now)', 'phase: EagleAuraStudioPreview.signaturePhase(at: now)'),
):
    assert screen.count(before) >= 1
    try:
        verify_preview_lifecycle(screen.replace(before, after))
    except (AssertionError, ValueError):
        pass
    else:
        raise AssertionError('Accepted preview lifecycle mutation: ' + before)
assert 'dockRainbowRGB' not in (CORE / 'EagleAuraStudioPreview.swift').read_text()
print('PASS: shared native Island/Dock images, black shadow,20fps previews, Reduce Motion static frames, active/visible gating and7rejected lifecycle mutations')
with tempfile.TemporaryDirectory(prefix='eagle-signature-policy-') as temporary:
    source = Path(temporary) / 'Fixture.swift'
    source.write_text(FIXTURE)
    for optimization in ('-Onone', '-O'):
        binary = Path(temporary) / ('debug' if optimization == '-Onone' else 'release')
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '6', '-strict-concurrency=complete',
                        '-warnings-as-errors', '-parse-as-library', optimization,
                        *[str(CORE / f'EagleAuraStudio{name}.swift') for name in
                          ('Mode','ModePolicy','Preview','DraftModes','ProfileState','Target','OperationPlan')],
                        str(source), '-o', str(binary)], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)
