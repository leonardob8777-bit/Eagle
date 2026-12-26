import Foundation

typealias AuraStudioMode = EagleAuraStudioMode

@MainActor class Host {
    var channel = "stable"
    var reads: [String] = []
    var releaseChannel: EagleReleaseChannel {
        reads.append(channel)
        return EagleFeaturePolicy.channel(from: channel)
    }
    func test(_ raw: Int, _ target: AuraStudioTarget) -> Int { fatalError() }
    func eligible(_ mode: AuraStudioMode, _ target: AuraStudioTarget) -> Bool { fatalError() }
}

@main struct Main {
    @MainActor static func main() {
        let a = PublicHost(), b = OwnedHost()
        var count = 0
        var decisions = 0
        for channel in ["stable", "beta", "experimental", "", "unknown", "STABLE"] {
            a.channel = channel; b.channel = channel
            for target in AuraStudioTarget.allCases {
                for raw in [Int.min, Int.max] + Array(-100...1000) {
                    a.reads = []; b.reads = []
                    let old = a.test(raw, target), new = b.test(raw, target)
                    if ![2,37,38,39,40].contains(raw) {
                        precondition(old == new && a.reads == b.reads)
                    }
                    let allowed = raw == 1 ||
                        ((raw == 4 || raw == 37) && target == .island) ||
                        ([38,39,40].contains(raw) && target == .dock)
                    precondition(new == (raw == 2 && target == .island ? 37 : (allowed ? raw : 1)))
                    let reads = (raw == 4 && target == .island) || (raw == 39 && target == .dock) ? [channel] : []
                    precondition(b.reads == reads)
                    count += 1
                }
                for mode in AuraStudioMode.allCases {
                    a.reads = []; b.reads = []
                    let old = a.eligible(mode, target), new = b.eligible(mode, target)
                    if ![.pulse,.eagle,.solidGlow,.solidRainbow,.eagleDock].contains(mode) {
                        precondition(old == new && a.reads == b.reads)
                    }
                    let expected = mode == .glow ||
                        (mode == .rainbow && target == .island) || (mode == .eagle && target == .island) ||
                        ([.solidGlow,.solidRainbow,.eagleDock].contains(mode) && target == .dock)
                    precondition(new == expected)
                    decisions += 1
                }
            }
        }
        // Injected decisions prove lazy evaluation even if feature policy changes later.
        var injected = 0
        for mode in AuraStudioMode.allCases {
            for island in [false, true] {
                for pulse in [false, true] {
                    for rainbow in [false, true] {
                        var events: [String] = []
                        func target() -> Bool { events.append("target"); return island }
                        let result = EagleAuraStudioModePolicy.allows(mode, isIsland: target(),
                            pulseAllowed: { events.append("pulse"); return pulse },
                            rainbowAllowed: { events.append("rainbow"); return rainbow })
                        let expected = mode == .glow ||
                            (mode == .rainbow && island && rainbow) || (mode == .eagle && island) ||
                            ([.solidGlow,.eagleDock].contains(mode) && !island) || (mode == .solidRainbow && !island && rainbow)
                        precondition(result == expected)
                        precondition(!events.contains("pulse"), "Pulse eligibility must not consult feature gates")
                        precondition(events == ([.eagle,.solidGlow,.eagleDock].contains(mode) ? ["target"] : mode == .solidRainbow ?
                            (island ? ["target"] : ["target", "rainbow"]) : mode == .rainbow ?
                            (island ? ["target", "rainbow"] : ["target"]) : []))
                        injected += 1
                    }
                }
            }
        }
        // The same instances observe channel changes; no caching of permissions.
        for channel in ["beta", "stable", "experimental", "corrupt", "beta"] {
            a.channel = channel; b.channel = channel
            let old = AuraStudioMode.allCases.filter { a.eligible($0, .island) }.map(\.rawValue)
            let new = AuraStudioMode.allCases.filter { b.eligible($0, .island) }.map(\.rawValue)
            precondition(old == (["beta", "experimental"].contains(channel) ? [1, 2, 4] : [1, 4]))
            precondition(new == [1, 4, 37])
            let dock = AuraStudioMode.allCases.filter { b.eligible($0, .dock) }.map(\.rawValue)
            precondition(dock == [1, 38, 39, 40])
        }
        print("PASS: \(count) normalization cases, \(decisions) eligibility cases, \(injected) injected lazy-policy cases and 5 channel transitions")
    }
}
