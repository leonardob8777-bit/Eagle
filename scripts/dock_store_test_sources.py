"""Keep isolated Store fixtures within the app's registered data-only sources."""
from eagle_project_paths import app_source_path
from verify_eagle_core_project_membership import APP_CORE_RELATIVE_PATHS, APP_ADAPTER_RELATIVE_PATHS


def store_sources(repo, *, localized=False):
    core = [
        app_source_path("EagleCore/Archives/EagleZIPArchive.swift"),
        app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift"),
        *(app_source_path(f"EagleCore/DockGallery/{name}.swift") for name in (
            "EagleDockGalleryTheme", "EagleDockGalleryCatalog", "EagleDockGalleryCatalogLoader",
            "EagleDockGalleryCatalogResponse", "EagleDockGalleryPackageDownloader",
            "EagleDockGalleryPackageValidation", "EagleDockGalleryPackageArchive",
            "EagleDockGalleryPackageInventory", "EagleDockGalleryCacheDirectory",
            "EagleDockGalleryCachedFrames", "EagleDockGalleryStagingDirectory",
            "EagleDockGalleryFrameDimensions", "EagleDockGalleryFrameWriter", "EagleDockGalleryCacheCommit",
        )),
    ]
    adapters = [
        app_source_path(f"EagleAdapters/DockGallery/{name}.swift") for name in (
            "EagleDockGalleryStore", "EagleDockGalleryPackagePreparation", "EagleDockGalleryPackagePreparer",
            "EagleDockGalleryPackageCache", "EagleDockGalleryFrameImage",
            "EagleDockGalleryFrameReceipt",
        )
    ]
    if localized:
        core.append(app_source_path("EagleCore/Localization/EagleLocalization.swift"))
    assert all(APP_CORE_RELATIVE_PATHS.count(path) == 1 for path in core)
    assert all(APP_ADAPTER_RELATIVE_PATHS.count(path) == 1 for path in adapters)
    assert all((repo / path).is_file() for path in core + adapters)
    return [repo / path for path in core], [repo / path for path in adapters]
