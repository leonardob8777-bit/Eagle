#!/usr/bin/env python3
"""Exercise the production Wallet Card gate and verify its two mutation flows."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
safety_source = (ROOT / app_source_path("EagleServices/Wallet/EagleWalletCardSafety.swift")).read_text()
card_source = (ROOT / app_source_path("views/tweaks/CardView.swift")).read_text()
styles_source = (ROOT / app_source_path("views/styles/CompleteStylesView.swift")).read_text()


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        assert end < len(source), f"Unbalanced declaration: {marker}"
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


gate = declaration(safety_source, "final class EagleWalletCardOperationGate")
assert "@MainActor\nfinal class EagleWalletCardOperationGate" in safety_source
assert "private var activeToken: UUID?" in gate
assert "guard activeToken == token else { return }" in gate
message = "Another card design change is in progress. Wait for it to finish and try again."
for language in ("Chinese", "Russian", "Vietnamese"):
    translations = (ROOT / app_source_path(f"config/Eagle{language}Text.swift")).read_text()
    assert f'"{message}":' in translations, f"Card busy message missing in {language}"

for method, writer in (
    ("private func applyreplace(", "fileAccess.writePreferLocal("),
    ("private func restoreimg(", "fileAccess.writePreferLocal("),
    ("private func applycardnum(", "writepassjson("),
    ("private func restorepassjson(", "writepassjson("),
):
    body = declaration(card_source, method)
    required_gate = (
        "canApplyArtworkCard(card)" if method == "private func applyreplace("
        else "canMutateCard(card)"
    )
    assert body.index(required_gate) < body.index("EagleWalletCardOperationGate.shared.begin()")
    assert "guard let context = mutationContext(for: card) else { return }" in body
    assert "activeMutationContext = context" in body
    assert "context.finish()" in body or "context: context, token: cardToken" in body
    assert body.index("EagleWalletCardOperationGate.shared.begin()") < body.index(writer), (
        f"{method} must reserve before writing Card"
    )
    assert "EagleWalletCardOperationGate.shared.end(cardToken)" in body or (
        "hotd0g-card" in body and "token: cardToken" in body
    ), f"{method} must retain or transfer its Card operation token"
assert card_source.count("EagleWalletCardOperationGate.shared.end(token)") >= 4

view_access = declaration(card_source, "private func canMutateCard(")
assert "EagleWalletCardMutationAdmission.allows(" in view_access
assert "access.admitsMutation(cardsProviderIdentity)" in view_access
artwork_gate = declaration(card_source, "private func canApplyArtworkCard(")
assert "canMutateCard(card)" in artwork_gate
assert "artworkApplyReady(for: card)" in artwork_gate
assert "canApplyArtworkCard(card)" in declaration(card_source, "private func applyTheme(")
assert "canOverwriteArtwork" not in declaration(card_source, "private func applycardnum(")
assert "canOverwriteArtwork" not in declaration(card_source, "private func restorepassjson(")
scan = declaration(card_source, "private func refresh(")
assert "guard !working, access.canDiscover else { return }" in scan
assert "guard let context = access.captureContext() else { return }" in scan
assert "let scanCards = context.scanCards" in scan
assert "let files = context.files" in scan
assert "self.cardsContext = context" in scan
assert "self.access.admitsDiscovery(providerIdentity)" in scan
assert "EagleWalletCardScanAdmission.accepts(" in scan
assert "sandboxReady: self.access.canDiscover" in scan
assert "self.cards = result.cards" in scan.split("EagleWalletCardScanAdmission.accepts(", 1)[1]
assert "invalidateCardContext()" in card_source.split(".onChange(of: access.canDiscover)", 1)[1]
assert "invalidateCardContext()" in card_source.split(".onChange(of: access.providerIdentity)", 1)[1]
reset = declaration(card_source, "private func invalidateCardContext(")
assert "cardScanID = UUID()" in reset and "cardsProviderIdentity = nil" in reset
assert "imageProviderIdentity = nil" in reset and "pendingcard = nil" in reset
assert "cardsContext?.finish()" in reset and "cardsContext = nil" in reset
assert "sandboxReady: access.canMutate" in view_access

gallery = (ROOT / app_source_path("views/tweaks/CardThemeGalleryView.swift")).read_text()
menu = declaration(card_source, "private var ownCardMenu: some View")
assert "begin(.restore)" in menu
assert ".disabled(!access.canMutate ||" in menu, "Restore must wait for Wallet access"
assert declaration(card_source, "private func begin(").index("guard access.canMutate") >= 0
errand = declaration(card_source, "private func run(")
for write in ("restoreimg(card: card)", "beginArtworkProbe(for: card", "shownumbereditor = true"):
    assert errand.index("guard access.canMutate else { return }") < errand.index(write)
bar = declaration(gallery, "private func bar(")
assert bar.index("if access.canMutate {") < bar.index("onApply(theme)")
tap = declaration(gallery, "private func apply(")
assert tap.index("guard !isCheckingCard") < tap.index("if access.canMutate {") < tap.index("onApply(theme)")

style_cases = (
    ("func apply(selection: CompleteStyleSelection, sceneToken: UUID? = nil)", "card: selection.cardPack != nil"),
    ("func apply(custom selection: CompleteCustomStyleSelection)", "card: selection.cardImage != nil"),
    ("func undoLastStyle()", "card: snapshot.changedComponents.contains(CompleteStyleComponent.card.rawValue)"),
    ("func restoreOriginals()", "card: true"),
)
for method, condition in style_cases:
    body = declaration(styles_source, method)
    assert condition in body, f"{method} lost its conditional Card reservation"
    assert body.index("reserveMutations(") < body.index("isWorking = true") < body.index("Task {")
    assert "defer { reservations.release() }" in body
guardian_entry = declaration(styles_source, "func restoreGuardianCheckpoint(_ source: EagleGuardianRestoreSource)")
guardian_restore = declaration(styles_source, "private func beginVerifiedGuardianRestore(")
assert guardian_entry.index("await EagleGuardianIO.shared.verify(source)") < guardian_entry.index(
    "beginVerifiedGuardianRestore(verified.snapshot"
)
assert "card: target.cardFile != nil" in guardian_restore
assert guardian_restore.index("reserveMutations(") < guardian_restore.index("Task {")
assert "defer { reservations.release() }" in guardian_restore

reservation = declaration(styles_source, "private func reserveMutations(")
assert reservation.index("reservePasscode(if: passcode)") < reservation.index("reserveCard(if: card)")
assert "passcodeReservation.release()" in reservation, "Card conflict must release Passcode"
assert "reservations.release()\n            lastResult" in declaration(
    styles_source, "func restoreOriginals()"
), "Restore validation error must release both reservations"

fixture = """import Foundation
@MainActor enum EagleLocalization {
    static func text(en: String, es: String) -> String { en }
}
""" + gate + "\n" + (ROOT / "scripts/verify_wallet_card_crossflow_gate.swift").read_text()

with tempfile.TemporaryDirectory(prefix="eagle-wallet-card-crossflow-") as directory:
    source = Path(directory) / "fixture.swift"
    executable = Path(directory) / "verify"
    source.write_text(fixture)
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source), "-o", str(executable),
    ], check=True, timeout=75)
    subprocess.run([str(executable)], check=True, timeout=15)
