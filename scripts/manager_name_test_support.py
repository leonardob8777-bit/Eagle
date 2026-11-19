"""Manager naming boundaries for source snapshots and isolated fixtures."""

import re

from project_banner_test_support import project_previous_project_banner


def project_previous_manager_name(source):
    """Restore the type/project labels used by frozen source comparisons."""
    source = project_previous_project_banner(source)
    return re.sub(r"\bEagleAccessManager\b", "laramgr", source)


def project_previous_manager_source(source):
    """Project only the manager's renamed type and two writer overloads.

    prepareEngine.overwriteFile is a separate, pre-existing contract and must
    retain its spelling when comparing against a frozen manager snapshot.
    """
    source = project_previous_manager_name(source)
    for signature in (
        "func overwriteFile(target: String, source: String, fallback_vfs: Bool = true)",
        "func overwriteFile(target: String, data: Data, fallback_vfs: Bool = true)",
        "self.overwriteFile(target: target, data: data)",
    ):
        assert source.count(signature) == 1, "Manager writer naming boundary changed"
        source = source.replace(signature, signature.replace("overwriteFile", "lara_overwritefile"), 1)
    return source


def require_no_manager_dependency(source):
    """Keep either manager identifier outside independently compiled components."""
    assert all(name not in source for name in ("laramgr", "EagleAccessManager")), \
        "Component depends on the application access manager"
