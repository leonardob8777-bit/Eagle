"""Project only the leading project label for frozen source comparisons."""

import re


def project_previous_project_banner(source):
    """Keep historical snapshots stable while preserving all author metadata."""
    # These files already used the Eagle project label before this cut.
    for filename in (
        "EagleApp.swift", "Eagle-Bridging-Header.h", "EagleFeatureProfile.swift",
    ):
        if source.startswith(f"//\n//  {filename}\n//  Eagle\n"):
            return source
    return re.sub(
        r"\A(//\n//  [^\n]+\n)//  Eagle\n",
        r"\1//  lara\n",
        source,
        count=1,
    )
