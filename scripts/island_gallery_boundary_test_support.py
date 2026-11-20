"""Project the Island style and access sources onto the earlier single file."""

from eagle_project_paths import app_source_path


ISLAND_STYLE = app_source_path("views/new/IslandGalleryView.swift")
ISLAND_EXECUTOR = app_source_path("EagleAdapters/Access/EagleIslandGalleryExecutor.swift")


def inline_island_executor(repo):
    style = (repo / ISLAND_STYLE).read_text()
    executor = (repo / ISLAND_EXECUTOR).read_text()
    imports = "import Foundation\nimport UIKit\n\n"
    assert executor.startswith(imports)
    assert executor[len(imports):].startswith("private final class IslandGalleryRemoteCallBox:")
    assert "RemoteCall" not in style and "find_process_pid" not in style
    return style + "\n" + executor[len(imports):]
