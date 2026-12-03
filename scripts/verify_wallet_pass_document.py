#!/usr/bin/env python3
"""Verify Wallet pass.json edits and the view's verified write flow."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
current = (root / app_source_path("views/tweaks/CardView.swift")).read_text()

def method(name):
    return current.split(f"    private func {name}(", 1)[1].split("    private func ", 1)[0]

apply = method("applycardnum")
restore = method("restorepassjson")
writer = method("writepassjson")
assert apply.index("readpassjson(for: card)") < apply.index("backuppassjsonifneeded(card: card)")
assert apply.index("backuppassjsonifneeded(card: card)") < apply.index("document.settingSuffix(newsuffix)")
assert apply.index("document.settingSuffix(newsuffix)") < apply.index("writepassjson(")
assert restore.index("backupService.readVerifiedBackup(") < restore.index("writepassjson(")
assert restore.index("readpassjson(for: card)") < restore.index("writepassjson(")
assert "EagleVerifiedFileTransaction.run(" in writer
assert "fileAccess.writePreferLocal(" in writer and "fileAccess.readCompletePreferLocal(" in writer
assert "case .recovered:" in apply and "case .recoveryUnverified:" in apply
assert "case .recovered:" in restore and "case .recoveryUnverified:" in restore
print("PASS: Wallet suffix backup, complete readback and recovery flow", flush=True)

swift = r'''
import Foundation
func require(_ condition: Bool, _ message: String) { precondition(condition, message) }
@main struct Tests {
    static func main() throws {
        let source: [String: Any] = [
            "primaryAccountSuffix": "1234", "other": true,
            "nested": ["count": 7, "text": "keep"]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: source)
        let document = EagleWalletPassDocument(data: bytes)!
        require(document.suffix == "1234", "Original suffix read")
        let edited = document.settingSuffix("  5678  ")!
        require(edited.trimmed == "5678", "Only surrounding whitespace trimmed")
        let decoded = try JSONSerialization.jsonObject(with: edited.data) as! [String: Any]
        require(decoded["primaryAccountSuffix"] as? String == "5678", "Edited suffix")
        require(decoded["other"] as? Bool == true, "Unrelated Boolean preserved")
        let nested = decoded["nested"] as! [String: Any]
        require(nested["count"] as? Int == 7 && nested["text"] as? String == "keep",
                "Unrelated nested values preserved")
        let text = String(data: edited.data, encoding: .utf8)!
        require(text.contains("\n") && text.range(of: "\"nested\"")!.lowerBound < text.range(of: "\"other\"")!.lowerBound,
                "Pretty-printed sorted keys preserved")
        require(document.suffix == "1234", "Preparing an edit does not mutate original document")
        let removed = document.settingSuffix("   ")!
        let removedObject = try JSONSerialization.jsonObject(with: removed.data) as! [String: Any]
        require(removed.trimmed.isEmpty && removedObject["primaryAccountSuffix"] == nil && removedObject["other"] != nil,
                "Empty suffix removes only its key")
        let newline = document.settingSuffix("\n42\n")!
        require(newline.trimmed == "\n42\n", "Newlines retain historical whitespace rule")
        require(EagleWalletPassDocument(data: Data("not json".utf8)) == nil, "Invalid JSON rejected")
        let array = try JSONSerialization.data(withJSONObject: ["wrong"])
        require(EagleWalletPassDocument(data: array) == nil, "Non-dictionary root rejected")
        let missing = try JSONSerialization.data(withJSONObject: ["other": true])
        require(EagleWalletPassDocument(data: missing)?.suffix == nil, "Missing suffix remains nil")
        let wrongType = try JSONSerialization.data(withJSONObject: ["primaryAccountSuffix": 1234])
        require(EagleWalletPassDocument(data: wrongType)?.suffix == nil, "Non-string suffix remains nil")
        print("PASS: suffix decode, edit, removal, trim policy, JSON format, unrelated fields and invalid input")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="eagle-wallet-pass-document-") as directory:
    folder = Path(directory)
    source = folder / "Tests.swift"
    source.write_text(swift)
    binary = folder / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-strict-concurrency=complete",
        "-warnings-as-errors", "-parse-as-library",
        str(root / app_source_path("EagleServices/Wallet/EagleWalletPassDocument.swift")),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
