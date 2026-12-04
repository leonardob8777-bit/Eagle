"""Project the split Dock screen and executor onto the frozen source references."""

from pathlib import Path

from eagle_project_paths import app_source_path


DOCK_EXECUTOR = app_source_path("EagleAdapters/Access/EagleDockGalleryExecutor.swift")
REPO = Path(__file__).resolve().parents[1]


def inline_dock_executor(view, repo=REPO):
    executor = (repo / DOCK_EXECUTOR).read_text()
    imports = "import Foundation\n\n"
    assert executor.startswith(imports)
    assert "RemoteCall" not in view
    # The screen reads SpringBoard's PID once to validate its active badge;
    # effect execution and native session ownership remain in the adapter.
    assert view.count("find_process_pid(") == 1
    assert "EagleSpringBoardEffectIdentity.isCurrent(" in view
    builtin_title, remote_title, executor = executor[len(imports):].split("\n}\n\n", 2)
    assert executor.startswith("private final class DockGalleryRemoteCallBox:")

    for model, title, separator in (
        ("EagleDockGalleryBuiltInTheme", builtin_title, "\n\n"),
        ("EagleDockGalleryTheme", remote_title, "\n"),
    ):
        header = f"extension {model} {{\n"
        marker = f"private {header}"
        assert title.startswith(header) and view.count(marker) == 1
        view = view.replace(marker, marker + title[len(header):] + separator, 1)

    for actual, frozen, count in (
        ("\nstruct DockGalleryApplyResult {", "\nprivate struct DockGalleryApplyResult {", 1),
        ("\nfinal class DockGalleryExecutor {", "\nprivate final class DockGalleryExecutor {", 1),
        ("\nstruct CurrentDockGalleryPort:", "\nprivate struct CurrentDockGalleryPort:", 1),
        ("    fileprivate func applyRemote(\n        _ theme:", "    func applyRemote(\n        _ theme:", 1),
        ("EagleDockGalleryBuiltInTheme", "DockGalleryStyle", 3),
        ("EagleDockGalleryTheme", "RemoteDockGalleryTheme", 3),
        ("EagleGalleryPosition", "GalleryPosition", 2),
    ):
        assert executor.count(actual) == count, actual
        executor = executor.replace(actual, frozen)

    screen = "struct DockGalleryView: View {"
    assert view.count(screen) == 1
    return view.replace(screen, executor + "\n" + screen, 1)
