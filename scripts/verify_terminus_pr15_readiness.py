#!/usr/bin/env python3
"""Verify PR #15 KRW route integration while keeping Eagle effects blocked."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "EagleSources/EagleCore/Access/EagleTerminusProfile.swift"
CARD = ROOT / "EagleSources/views/new/EagleTerminusKernelCard.swift"
TARGET_PROFILE = ROOT / "EagleSources/Terminus/sources/krw/target_profile.m"
KRW_SOURCE = ROOT / "EagleSources/Terminus/sources/krw/krw.m"
SELF_ID = ROOT / "EagleSources/TerminusIdentity/EagleTerminusSelfIdentityCore.c"
PREFLIGHT = ROOT / "EagleSources/TerminusRemote/EagleTerminusSpringBoardPreflight.m"
DOC = ROOT / "docs/terminus-pr15-eagle-readiness.md"

profile = PROFILE.read_text()
card = CARD.read_text()
target_profile = TARGET_PROFILE.read_text()
krw = KRW_SOURCE.read_text()
self_id = SELF_ID.read_text()
preflight = PREFLIGHT.read_text()
doc = DOC.read_text()

assert 'case iPhone16_2_24A446' in profile
assert 'static let profile: EagleTerminusProfile = .iPhone16_2_24A446' in profile
assert 'static let machine = "iPhone16,2"' in profile
assert 'static let systemBuild = "24A446"' in profile
assert 'var eagleEffectsAvailable: Bool { false }' in profile
assert '.identifier = "iphone16,2-24A446"' in target_profile
assert '.zeroTemplate = "zero_h18_template"' in target_profile
assert 'ProfileAcceptsCompletedModelLoad' in krw
assert 'retargetableH18Seed' in krw
assert 'UINT64_C(0xfffffff00b3a4208)' in self_id
assert 'EagleTerminusSpringBoardDemoRouteDuo24A446Phone16' in preflight
assert 'EagleTerminusPR15Assessment.matches' in card
assert 'EagleTerminusPR15Assessment.summary' in card
assert 'eagleEffectsAvailable' in card
assert "PR #15" in doc
assert ".iPhone16_2_24A446" in doc
assert "122 y 123" in doc
print("PASS: PR15 KRW route is integrated in Terminus, SelfIdentity and Preflight; Eagle effects remain explicitly unavailable")
