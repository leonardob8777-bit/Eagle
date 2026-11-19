#!/usr/bin/env python3
"""Verify Eagle's pure Wallet pass.json edit and the view's backup ordering."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from project_banner_test_support import project_previous_project_banner

root = Path(__file__).resolve().parents[1]
view_path = app_source_path("views/tweaks/CardView.swift")
before = subprocess.check_output(
    ["git", "show", "0e54808:lara/views/tweaks/CardView.swift"], cwd=root, text=True,
)
assert before.count("LaraL10n.text(") == 42
before = before.replace("LaraL10n.text(", "EagleLocalization.text(")
current = (root / view_path).read_text()
# Safety delta: backup/restore/document reads now require complete file data.
current = current.replace("backupService.readVerifiedBackup(", "fileAccess.readPreferLocal(")
current = current.replace("fileAccess.readCompletePreferLocal(", "fileAccess.readPreferLocal(")
seams = [
    ("    private func readcardnum(for card: carditem) -> String? {", "    private func backuppassjsonifneeded("),
    ("    private func applycardnum(card: carditem, newsuffix: String) {", "    private func restorepassjson("),
]
for start, end in seams:
    assert before.count(start) == current.count(start) == 1
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    if "applycardnum" in start:
        old_statuses = [line.strip() for line in old_body.splitlines() if "status = EagleLocalization.text(" in line]
        new_statuses = [line.strip() for line in new_body.splitlines() if "status = EagleLocalization.text(" in line]
        assert new_statuses == old_statuses[:1] + ["status = EagleLocalization.text("] + old_statuses[1:], "Existing card number alerts changed"
        assert new_body.index("readpassjson(for: card)") < new_body.index("backuppassjsonifneeded(card: card)")
        assert new_body.index("backuppassjsonifneeded(card: card)") < new_body.index("document.settingSuffix(newsuffix)")
        assert new_body.index("document.settingSuffix(newsuffix)") < new_body.index("fileAccess.writePreferLocal(")
    before = before.replace(start + old_body, start + "<pass document seam>\n", 1)
    current = current.replace(start + new_body, start + "<pass document seam>\n", 1)
backup_property = "    private var backupService: EagleWalletCardBackupService { .init(files: fileAccess) }\n"
assert current.count(backup_property) == 1
current = current.replace(backup_property, "", 1)
for start, end in [
    ("    private func applyreplace(", "    private func backupifneeded("),
    ("    private func backupifneeded(", "    private func restoreimg("),
    ("    private func backuppassjsonifneeded(", "    private func applycardnum("),
]:
    old_body = before.split(start, 1)[1].split(end, 1)[0]
    new_body = current.split(start, 1)[1].split(end, 1)[0]
    before = before.replace(start + old_body, start + "<backup seam>\n", 1)
    current = current.replace(start + new_body, start + "<backup seam>\n", 1)
assert before.count("LaraAccessView(compact: true)") == 1
before = before.replace("LaraAccessView(compact: true)", "EagleAccessView(compact: true)", 1)
assert before == project_previous_project_banner(current), "Wallet UI, file access, restore or cache flow changed outside documented seams"
print("PASS: Card view parity outside pass.json seams; backup and write ordering preserved", flush=True)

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
