#!/usr/bin/env python3
"""Exercise Eagle's production public-like coordinator without making network requests."""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
LIKES = ROOT / "EagleSources/EagleCore/Likes/EagleLikes.swift"
COORDINATOR = ROOT / "EagleSources/EagleCore/Likes/EagleLikeMutationCoordinator.swift"


def main():
    source = LIKES.read_text()
    assert "mutations.setLiked(" in source
    assert "mutations.preservingPending(" in source
    assert "lastRefresh[kind] = nil" in source
    assert "await self?.send(kind, key, liked: desired)" in source
    assert "await mutations.backfill(" in source
    with tempfile.TemporaryDirectory(prefix="eagle-like-mutation-") as directory:
        binary = Path(directory) / "verify-like-mutation"
        subprocess.run([
            "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
            str(COORDINATOR), str(ROOT / "scripts/verify_eagle_like_mutation_order.swift"),
            "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    main()
