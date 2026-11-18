import Foundation

/// Wallet card inventory extracted from CardView. Discovery reads directory
/// names only; card editing, backup and restore remain in the feature.
struct EagleWalletCard: Identifiable, Sendable {
    let id: String
    let imgpath: String
    let dirpath: String
    let bundlename: String
    let bgfilename: String
}

struct EagleWalletCardDiscovery {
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

    private static let cardFiles = [
        "cardBackground@2x.png",
        "cardBackgroundCombined@2x.png",
        "cardBackgroundCombined-watch@2x.png"
    ]

    func scan() -> [EagleWalletCard] {
        for root in roots {
            let bundles = collectCardBundles(in: root)
            if !bundles.isEmpty {
                return bundles
            }
        }

        for container in passDirectories {
            let topEntries = listDirectory(container)
            for primary in ["Cards", "Passes", "Wallet"] where topEntries.contains(primary) {
                let candidate = joinPath(container, primary)
                let bundles = collectCardBundles(in: candidate)
                if !bundles.isEmpty { return bundles }
                let nested = joinPath(candidate, "Cards")
                let nestedBundles = collectCardBundles(in: nested)
                if !nestedBundles.isEmpty { return nestedBundles }
            }
        }
        return []
    }

    private func collectCardBundles(in cardsRoot: String) -> [EagleWalletCard] {
        let entries = listDirectory(cardsRoot)
        guard !entries.isEmpty else { return [] }

        var bundles: [EagleWalletCard] = []
        var seenDirs: Set<String> = []
        for entry in entries where entry != "." && entry != ".." {
            let candidateDir = joinPath(cardsRoot, entry)
            if let bgFile = cardBackgroundFile(in: candidateDir) {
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

            let nestedEntries = listDirectory(candidateDir)
            for nested in nestedEntries where nested != "." && nested != ".." {
                let nestedDir = joinPath(candidateDir, nested)
                if let bgFile = cardBackgroundFile(in: nestedDir),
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
        return bundles
    }

    private func cardBackgroundFile(in cardDir: String) -> String? {
        let files = listDirectory(cardDir)
        guard !files.isEmpty else { return nil }
        for name in Self.cardFiles where files.contains(name) {
            return name
        }
        return nil
    }

    private func listDirectory(_ path: String) -> [String] {
        for variant in Self.pathVariants(for: path) {
            do {
                return try fileManager.contentsOfDirectory(atPath: variant)
            } catch {
                continue
            }
        }
        return []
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
