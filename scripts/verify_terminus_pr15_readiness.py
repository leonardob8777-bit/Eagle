#!/usr/bin/env python3
"""Keep PR #15 assessment separate from live Eagle effect admission."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "EagleSources/EagleCore/Access/EagleTerminusProfile.swift"
CARD = ROOT / "EagleSources/views/new/EagleTerminusKernelCard.swift"
DOC = ROOT / "docs/terminus-pr15-eagle-readiness.md"

profile = PROFILE.read_text()
card = CARD.read_text()
doc = DOC.read_text()

assert 'static let machine = "iPhone16,2"' in profile
assert 'static let systemBuild = "24A446"' in profile
assert 'var eagleEffectsAvailable: Bool { false }' in profile
assert 'EagleTerminusPR15Assessment.matches' in card
assert 'EagleTerminusPR15Assessment.summary' in card
assert 'eagleEffectsAvailable' in card
assert "PR #15" in doc
assert "no se añade a la tabla de perfiles activos" in doc
assert "conserva el IPA 122" in doc
print("PASS: PR15 candidate is visible as upstream assessment; Eagle effects remain explicitly unavailable")
