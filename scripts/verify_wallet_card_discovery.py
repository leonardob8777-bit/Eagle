#!/usr/bin/env python3
"""Check Wallet discovery and the Card screen's handling of scan outcomes."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
view = (root / app_source_path("views/tweaks/CardView.swift")).read_text()
legacy = (root / app_source_path("views/tweaks/TweaksView.swift")).read_text()
assert "let scanCards = context.scanCards" in view
assert "let result = scanCards()" in view
assert "self.cardScanStatus = result.status" in view
assert "case .unreadable:" in view and "case .unknownLayout:" in view
assert 'NavigationLink("Card Overwrite", destination: CardView())' in legacy
assert 'NavigationLink("Card Overwrite", destination: CardView())\n                            .disabled(!mgr.sbxready)' not in legacy, 'Card must open for its alternative access probe'

fixture = r'''
import Foundation

func require(_ condition: Bool, _ message: String) { precondition(condition, message) }

@main struct Tests {
    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let empty = base.appendingPathComponent("empty", isDirectory: true)
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        let emptyResult = EagleWalletCardDiscovery(roots: [empty.path], passDirectories: []).scanDetailed()
        require(emptyResult.cards.isEmpty && emptyResult.status == .emptyVerified,
                "A readable empty card root is verified empty")

        let direct = base.appendingPathComponent("direct", isDirectory: true)
        let card = direct.appendingPathComponent("BundleA", isDirectory: true)
        try fm.createDirectory(at: card, withIntermediateDirectories: true)
        let bytes = Data([1, 2, 3])
        try bytes.write(to: card.appendingPathComponent("cardBackground@2x.png"))
        try Data([4]).write(to: card.appendingPathComponent("cardBackgroundCombined@2x.png"))
        let directResult = EagleWalletCardDiscovery(roots: [empty.path, direct.path], passDirectories: []).scanDetailed()
        require(directResult.status == .found && directResult.cards.count == 1, "Direct card discovery")
        require(directResult.cards[0].id == card.path && directResult.cards[0].dirpath == card.path
                && directResult.cards[0].bundlename == "BundleA"
                && directResult.cards[0].bgfilename == "cardBackground@2x.png",
                "Direct identity and preferred background")
        require(directResult.cards[0].imgpath == card.appendingPathComponent("cardBackground@2x.png").path,
                "Direct image path")
        require(EagleWalletCardDiscovery(roots: [direct.path], passDirectories: []).scan().count == 1,
                "Legacy inventory API remains available")

        let nestedRoot = base.appendingPathComponent("nested", isDirectory: true)
        let inner = nestedRoot.appendingPathComponent("Group/Inner", isDirectory: true)
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data([5]).write(to: inner.appendingPathComponent("cardBackgroundCombined-watch@2x.png"))
        let nestedResult = EagleWalletCardDiscovery(roots: [nestedRoot.path], passDirectories: []).scanDetailed()
        require(nestedResult.status == .found && nestedResult.cards.count == 1
                && nestedResult.cards[0].bundlename == "Group/Inner",
                "Nested bundle discovery")

        let passes = base.appendingPathComponent("passes", isDirectory: true)
        let fallback = passes.appendingPathComponent("Wallet/WalletCard", isDirectory: true)
        try fm.createDirectory(at: fallback, withIntermediateDirectories: true)
        try Data([6]).write(to: fallback.appendingPathComponent("cardBackgroundCombined@2x.png"))
        let fallbackResult = EagleWalletCardDiscovery(roots: [empty.path], passDirectories: [passes.path]).scanDetailed()
        require(fallbackResult.status == .found && fallbackResult.cards.count == 1
                && fallbackResult.cards[0].bundlename == "WalletCard",
                "Pass-directory fallback discovery")

        let unknown = base.appendingPathComponent("unknown", isDirectory: true)
        try fm.createDirectory(at: unknown.appendingPathComponent("UnrecognizedPass"), withIntermediateDirectories: true)
        try Data([7]).write(to: unknown.appendingPathComponent("UnrecognizedPass/artwork.heic"))
        let unknownResult = EagleWalletCardDiscovery(roots: [unknown.path], passDirectories: []).scanDetailed()
        require(unknownResult.cards.isEmpty && unknownResult.status == .unknownLayout,
                "Unrecognized populated layout must not be called empty")
        let missingResult = EagleWalletCardDiscovery(roots: [base.appendingPathComponent("missing").path],
                                                     passDirectories: []).scanDetailed()
        require(missingResult.cards.isEmpty && missingResult.status == .unknownLayout,
                "Missing known paths do not establish an empty Wallet")

        let denied = base.appendingPathComponent("denied", isDirectory: true)
        try fm.createDirectory(at: denied, withIntermediateDirectories: true)
        let deniedAliases = Set(EagleWalletCardDiscovery.pathVariants(for: denied.path))
        let denyListing: (String) throws -> [String] = { path in
            if deniedAliases.contains(path) {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
            }
            return try fm.contentsOfDirectory(atPath: path)
        }
        let deniedResult = EagleWalletCardDiscovery(roots: [denied.path], passDirectories: [],
                                                   listEntries: denyListing).scanDetailed()
        require(deniedResult.cards.isEmpty && deniedResult.status == .unreadable,
                "Permission denial must be visible to Card")
        let mixedResult = EagleWalletCardDiscovery(roots: [empty.path, denied.path], passDirectories: [],
                                                  listEntries: denyListing).scanDetailed()
        require(mixedResult.cards.isEmpty && mixedResult.status == .unreadable,
                "Unreadable paths cannot be masked by another empty path")
        let childRoot = base.appendingPathComponent("child-denied", isDirectory: true)
        let child = childRoot.appendingPathComponent("BundleB", isDirectory: true)
        try fm.createDirectory(at: child, withIntermediateDirectories: true)
        let childAliases = Set(EagleWalletCardDiscovery.pathVariants(for: child.path))
        let childListing: (String) throws -> [String] = { path in
            if childAliases.contains(path) {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
            }
            return try fm.contentsOfDirectory(atPath: path)
        }
        let childResult = EagleWalletCardDiscovery(roots: [childRoot.path], passDirectories: [],
                                                  listEntries: childListing).scanDetailed()
        require(childResult.cards.isEmpty && childResult.status == .unreadable,
                "An unreadable card bundle cannot be called an empty collection")

        // This is the production schema with synthetic directory metadata.
        // No real Wallet directory or card file is accessed through a service.
        let remoteRoot = base.appendingPathComponent("sandbox-hidden-cards").path
        let remoteCard = remoteRoot + "/SyntheticCard.pkpass"
        var fallbackCalls = 0
        let fallbackListing: (String) throws -> [String] = { path in
            fallbackCalls += 1
            if path == remoteRoot { return ["SyntheticCard.pkpass"] }
            if path == remoteCard { return ["cardBackground@2x.png"] }
            throw NSError(domain: NSPOSIXErrorDomain, code: 2)
        }
        let remoteResult = EagleWalletCardDiscovery(
            roots: [remoteRoot], passDirectories: [],
            fallbackListEntries: fallbackListing
        ).scanDetailed()
        require(remoteResult.status == .found && remoteResult.cards.count == 1 &&
                remoteResult.cards[0].imgpath == remoteCard + "/cardBackground@2x.png" &&
                fallbackCalls == 2,
                "Existing metadata reader discovers the same supported schema when local paths are absent")
        fallbackCalls = 0
        let localFirst = EagleWalletCardDiscovery(
            roots: [direct.path], passDirectories: [],
            fallbackListEntries: fallbackListing
        ).scanDetailed()
        require(localFirst.status == .found && fallbackCalls == 0,
                "A readable local layout never invokes the fallback service")
        let deniedFallback = EagleWalletCardDiscovery(
            roots: [remoteRoot], passDirectories: [],
            listEntries: { _ in
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
            },
            fallbackListEntries: fallbackListing
        ).scanDetailed()
        require(deniedFallback.status == .found,
                "The existing metadata service may resolve a local sandbox denial")
        let unavailableFallback = EagleWalletCardDiscovery(
            roots: [remoteRoot], passDirectories: [],
            fallbackListEntries: { _ in
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
            }
        ).scanDetailed()
        require(unavailableFallback.status == .unreadable && unavailableFallback.cards.isEmpty,
                "Unavailable or stale fallback cannot imply a recognized layout")
        let unknownFallback = EagleWalletCardDiscovery(
            roots: [remoteRoot], passDirectories: [],
            fallbackListEntries: { path in
                if path == remoteRoot { return ["SyntheticCard.pkpass"] }
                if path == remoteCard { return ["unsupported.png"] }
                throw NSError(domain: NSPOSIXErrorDomain, code: 2)
            }
        ).scanDetailed()
        require(unknownFallback.status == .unknownLayout && unknownFallback.cards.isEmpty,
                "Fallback cannot guess new artwork filenames or schemas")
        var visitedEscapedPath = false
        let invalidEntry = EagleWalletCardDiscovery(
            roots: [remoteRoot], passDirectories: [],
            fallbackListEntries: { path in
                if path == remoteRoot { return ["../../outside", "SyntheticCard.pkpass"] }
                visitedEscapedPath = true
                return ["cardBackground@2x.png"]
            }
        ).scanDetailed()
        require(invalidEntry.status == .unknownLayout && invalidEntry.cards.isEmpty && !visitedEscapedPath,
                "A service directory entry must be a single name and cannot expand discovery paths")
        var visitedDotComponent = false
        let dotEntries = EagleWalletCardDiscovery(
            roots: [remoteRoot], passDirectories: [],
            fallbackListEntries: { path in
                if path == remoteRoot { return [".", "..", "SyntheticCard.pkpass"] }
                if path == remoteCard { return [".", "..", "cardBackground@2x.png"] }
                visitedDotComponent = true
                throw NSError(domain: NSPOSIXErrorDomain, code: 2)
            }
        ).scanDetailed()
        require(dotEntries.status == .found && dotEntries.cards.count == 1 && !visitedDotComponent,
                "Dot components are excluded before traversal while valid directory entries remain supported")

        require(EagleWalletCardDiscovery.pathVariants(for: "/var/mobile/example") ==
                ["/var/mobile/example", "/private/var/mobile/example"], "Var alias order")
        require(EagleWalletCardDiscovery.pathVariants(for: "/private/var/mobile/example") ==
                ["/private/var/mobile/example", "/var/mobile/example"], "Private-var alias order")
        require(EagleWalletCardDiscovery.pathVariants(for: "/tmp/example") == ["/tmp/example"],
                "Unrelated path unchanged")
        require(try Data(contentsOf: card.appendingPathComponent("cardBackground@2x.png")) == bytes,
                "Discovery must not write card files")
        print("PASS: local-first metadata fallback, supported schema, unavailable/stale rejection, bounded names; legacy discovery and read-only files")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="eagle-wallet-discovery-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(fixture)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete",
        "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Wallet/EagleWalletCardDiscovery.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary), str(folder)], check=True, timeout=20)
