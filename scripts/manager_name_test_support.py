"""Manager naming boundaries for source snapshots and isolated fixtures."""

import re


def project_previous_manager_name(source):
    """Restore the type spelling used by the frozen source comparisons."""
    return re.sub(r"\bEagleAccessManager\b", "laramgr", source)


def require_no_manager_dependency(source):
    """Keep either manager identifier outside independently compiled components."""
    assert all(name not in source for name in ("laramgr", "EagleAccessManager")), \
        "Component depends on the application access manager"
