import Foundation

/// Wallet card inventory extracted from CardView. Discovery reads directory
/// names only; card editing, backup and restore remain in the feature.
nonisolated struct EagleWalletCard: Identifiable, Sendable {
    let id: String
    let imgpath: String
    let dirpath: String
    let bundlename: String
    let bgfilename: String
}

/// A readable Wallet folder with no supported artwork is different from a
/// folder that Eagle could not inspect or a layout Eagle does not recognize.
nonisolated struct EagleWalletCardScanResult: Sendable {
    nonisolated enum Status: Sendable {
        case found
        case emptyVerified
        case unreadable
        case unknownLayout
    }

    let cards: [EagleWalletCard]
    let status: Status
}

nonisolated struct EagleWalletCardDiscovery {
    var roots: [String] = [
        "/var/mobile/Library/Passes/Cards",
        "/private/var/mobile/Library/Passes/Cards",
        "/var/mobile/Library/Passes/Passes/Cards",
        "/private/var/mobile/Library/Passes/Passes/Cards"
    ]
    var passDirectories: [String] = [
        "/var/mobile/Library/Passes",
        "/private/var/mobile/Library/Passes"
    ]
    var fileManager: FileManager = .default
    /// Optional directory reader for deterministic diagnostics and tests.
    var listEntries: ((String) throws -> [String])? = nil
    /// An existing, generation-bound service may inspect directory names when
    /// the app sandbox cannot list an otherwise supported Wallet layout.
    var fallbackListEntries: ((String) throws -> [String])? = nil

    private static let cardFiles = [
        "cardBackground@2x.png",
        "cardBackgroundCombined@2x.png",
        "cardBackgroundCombined-watch@2x.png"
    ]

    /// Preserve the original inventory API for callers that only need cards.
    func scan() -> [EagleWalletCard] {
        scanDetailed().cards
    }

    func scanDetailed() -> EagleWalletCardScanResult {
        var observation = Observation()
        for root in roots {
            let bundles = collectCardBundles(in: root, observation: &observation)
            if !bundles.isEmpty {
                return EagleWalletCardScanResult(cards: bundles, status: .found)
            }
        }

        for container in passDirectories {
            guard let topEntries = listedEntries(in: container, observation: &observation) else { continue }
            observation.readableParent = true
            if !topEntries.isEmpty && !topEntries.contains(where: { ["Cards", "Passes", "Wallet"].contains($0) }) {
                observation.unknownContent = true
            }
            for primary in ["Cards", "Passes", "Wallet"] where topEntries.contains(primary) {
                let candidate = joinPath(container, primary)
                let bundles = collectCardBundles(in: candidate, observation: &observation)
                if !bundles.isEmpty {
                    return EagleWalletCardScanResult(cards: bundles, status: .found)
                }
                let nested = joinPath(candidate, "Cards")
                let nestedBundles = collectCardBundles(in: nested, observation: &observation)
                if !nestedBundles.isEmpty {
                    return EagleWalletCardScanResult(cards: nestedBundles, status: .found)
                }
            }
        }
        let status: EagleWalletCardScanResult.Status
        if observation.unreadable {
            status = .unreadable
        } else if observation.unknownContent {
            status = .unknownLayout
        } else if observation.readableCandidate || observation.readableParent {
            status = .emptyVerified
        } else {
            status = .unknownLayout
        }
        return EagleWalletCardScanResult(cards: [], status: status)
    }

    private struct Observation {
        var readableCandidate = false
        var readableParent = false
        var unreadable = false
        var unknownContent = false
    }

    private enum DirectoryListing {
        case entries([String])
        case missing
        case unreadable
    }

    private func collectCardBundles(in cardsRoot: String, observation: inout Observation) -> [EagleWalletCard] {
        guard let entries = listedEntries(in: cardsRoot, observation: &observation) else { return [] }
        observation.readableCandidate = true
        guard !entries.isEmpty else { return [] }

        var bundles: [EagleWalletCard] = []
        var seenDirs: Set<String> = []
        for entry in entries where entry != "." && entry != ".." {
            let candidateDir = joinPath(cardsRoot, entry)
            if let bgFile = cardBackgroundFile(in: candidateDir, observation: &observation) {
                if !seenDirs.contains(candidateDir) {
                    bundles.append(EagleWalletCard(
                        id: candidateDir,
                        imgpath: joinPath(candidateDir, bgFile),
                        dirpath: candidateDir,
                        bundlename: entry,
                        bgfilename: bgFile
                    ))
                    seenDirs.insert(candidateDir)
                }
                continue
            }

            guard let nestedEntries = listedEntries(in: candidateDir, observation: &observation) else { continue }
            for nested in nestedEntries where nested != "." && nested != ".." {
                let nestedDir = joinPath(candidateDir, nested)
                if let bgFile = cardBackgroundFile(in: nestedDir, observation: &observation),
                   !seenDirs.contains(nestedDir) {
                    bundles.append(EagleWalletCard(
                        id: nestedDir,
                        imgpath: joinPath(nestedDir, bgFile),
                        dirpath: nestedDir,
                        bundlename: "\(entry)/\(nested)",
                        bgfilename: bgFile
                    ))
                    seenDirs.insert(nestedDir)
                }
            }
        }
        if bundles.isEmpty { observation.unknownContent = true }
        return bundles
    }

    private func cardBackgroundFile(in cardDir: String, observation: inout Observation) -> String? {
        guard let files = listedEntries(in: cardDir, observation: &observation) else { return nil }
        guard !files.isEmpty else { return nil }
        for name in Self.cardFiles where files.contains(name) {
            return name
        }
        return nil
    }

    private func listedEntries(in path: String, observation: inout Observation) -> [String]? {
        switch listDirectory(path) {
        case .entries(let entries):
            let entries = entries.filter { $0 != "." && $0 != ".." }
            // A directory service returns names, never paths. Do not let an
            // unexpected entry escape the supported discovery roots.
            guard entries.allSatisfy({
                !$0.isEmpty && !$0.contains("/") && !$0.contains("\0")
            }) else {
                observation.unknownContent = true
                return nil
            }
            return entries
        case .missing: return nil
        case .unreadable:
            observation.unreadable = true
            return nil
        }
    }

    private func listDirectory(_ path: String) -> DirectoryListing {
        var unreadable = false
        for variant in Self.pathVariants(for: path) {
            do {
                if let listEntries {
                    return .entries(try listEntries(variant))
                }
                return .entries(try fileManager.contentsOfDirectory(atPath: variant))
            } catch {
                if !Self.isMissingOrNotDirectory(error as NSError) { unreadable = true }
            }
        }
        if let fallbackListEntries {
            for variant in Self.pathVariants(for: path) {
                do {
                    return .entries(try fallbackListEntries(variant))
                } catch {
                    if !Self.isMissingOrNotDirectory(error as NSError) { unreadable = true }
                }
            }
        }
        return unreadable ? .unreadable : .missing
    }

    private static func isMissingOrNotDirectory(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain,
           [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, [2, 20].contains(error.code) {
            return true
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isMissingOrNotDirectory(underlying)
        }
        return false
    }

    static func pathVariants(for path: String) -> [String] {
        var variants = [path]
        if path.hasPrefix("/private/var/") {
            variants.append(String(path.dropFirst("/private".count)))
        } else if path.hasPrefix("/var/") {
            variants.append("/private" + path)
        }
        var unique: [String] = []
        for variant in variants where !unique.contains(variant) {
            unique.append(variant)
        }
        return unique
    }

    private func joinPath(_ parent: String, _ child: String) -> String {
        if parent.hasSuffix("/") { return parent + child }
        return parent + "/" + child
    }
}
