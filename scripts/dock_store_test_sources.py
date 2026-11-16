"""Keep isolated Store fixtures within the app's registered data-only sources."""
from verify_eagle_core_project_membership import APP_CORE_RELATIVE_PATHS, APP_ADAPTER_RELATIVE_PATHS


def store_sources(repo, *, localized=False):
    core = [
        "lara/EagleCore/Archives/EagleZIPArchive.swift",
        *("lara/EagleCore/DockGallery/" + name + ".swift" for name in (
            "EagleDockGalleryTheme", "EagleDockGalleryCatalog", "EagleDockGalleryCatalogLoader",
            "EagleDockGalleryCatalogResponse", "EagleDockGalleryPackageDownloader",
            "EagleDockGalleryPackageValidation", "EagleDockGalleryPackageArchive",
            "EagleDockGalleryPackageInventory", "EagleDockGalleryCacheDirectory",
            "EagleDockGalleryCachedFrames", "EagleDockGalleryStagingDirectory",
            "EagleDockGalleryFrameDimensions", "EagleDockGalleryFrameWriter", "EagleDockGalleryCacheCommit",
        )),
    ]
    adapters = [
        "lara/EagleAdapters/DockGallery/" + name + ".swift" for name in (
            "EagleDockGalleryStore", "EagleDockGalleryPackagePreparation", "EagleDockGalleryPackagePreparer",
            "EagleDockGalleryPackageCache", "EagleDockGalleryFrameImage",
        )
    ]
    if localized:
        core.append("lara/EagleCore/Localization/EagleLocalization.swift")
    assert all(APP_CORE_RELATIVE_PATHS.count(path) == 1 for path in core)
    assert all(APP_ADAPTER_RELATIVE_PATHS.count(path) == 1 for path in adapters)
    assert all((repo / path).is_file() for path in core + adapters)
    return [repo / path for path in core], [repo / path for path in adapters]
