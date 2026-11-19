"""Project current Dock and Island Gallery text calls onto frozen source references."""

import re

from manager_name_test_support import project_previous_manager_name


def project_previous_gallery_localization(source):
    source = project_previous_manager_name(source)
    assert not re.search(r"\bLaraL10n\b", source), "Gallery source uses the legacy localization name"
    return re.sub(r"\bEagleLocalization\.text\(", "LaraL10n.text(", source)
