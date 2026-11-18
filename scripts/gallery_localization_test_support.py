"""Project current Dock and Island Gallery text calls onto frozen source references."""

import re


def project_previous_gallery_localization(source):
    assert not re.search(r"\bLaraL10n\b", source), "Gallery source uses the legacy localization name"
    return re.sub(r"\bEagleLocalization\.text\(", "LaraL10n.text(", source)
