import Foundation

@main
struct VerifyDirtyZeroSelection {
    static func main() {
        let safe = ZeroTweak(
            name: "Safe", icon: "checkmark", minSupportedVersion: 17.0,
            maxSupportedVersion: 18.9, paths: ["/System/approved"]
        )
        let risky = ZeroTweak(
            name: "Risky", icon: "exclamationmark", minSupportedVersion: 17.0,
            maxSupportedVersion: 26.9, paths: ["/System/risky"]
        )
        let catalog = [
            ZeroSection(name: "Normal", icon: "checkmark", tweaks: [safe]),
            ZeroSection(name: "Risky Tweaks", icon: "exclamationmark", tweaks: [risky])
        ]
        var persistedSafe = safe
        persistedSafe.isOn = true
        persistedSafe.paths = ["/private/injected"]
        var persistedRisky = risky
        persistedRisky.isOn = true
        let saved = [
            ZeroSection(name: "Normal", icon: "checkmark", tweaks: [persistedSafe]),
            ZeroSection(name: "Risky Tweaks", icon: "exclamationmark", tweaks: [persistedRisky]),
            ZeroSection(name: "Unknown", icon: "questionmark", tweaks: [
                ZeroTweak(name: "Injected", icon: "xmark", isOn: true, paths: ["/private/unknown"])
            ])
        ]
        let old = TweakArray.eligibleSelections(
            saved: saved, catalog: catalog, version: 18.6, allowRisky: false
        )
        precondition(old.count == 1 && old[0].paths == ["/System/approved"])
        let riskyAllowed = TweakArray.eligibleSelections(
            saved: saved, catalog: catalog, version: 18.6, allowRisky: true
        )
        precondition(riskyAllowed.count == 2 && riskyAllowed[1].paths == ["/System/risky"])
        let upgraded = TweakArray.eligibleSelections(
            saved: saved, catalog: catalog, version: 26.0, allowRisky: false
        )
        precondition(upgraded.isEmpty, "Hidden legacy selection must not execute after upgrade")
        let upgradedRisky = TweakArray.eligibleSelections(
            saved: saved, catalog: catalog, version: 26.0, allowRisky: true
        )
        precondition(upgradedRisky.count == 1 && upgradedRisky[0].paths == ["/System/risky"])
        print("PASS: dirtyZero canonical paths, OS range, risky gate and unknown selection rejection")
    }
}
