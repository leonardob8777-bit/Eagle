#!/usr/bin/env python3
"""Verify approved Core, adapter and app-service sources using project metadata only.

This gate does not invoke Xcode, read source contents, or run project build phases.
It intentionally supports the current synchronized-root layout and fails when
new metadata would require a broader interpretation of source membership.
"""

from __future__ import annotations

import argparse
import copy
import json
from pathlib import Path, PurePosixPath
import stat
import subprocess
import tempfile

from eagle_project_paths import APP_SOURCE_DIRECTORY, app_source_path


APP_CORE_RELATIVE_PATHS = tuple(map(app_source_path, (
    "EagleCore/Media/EagleCustomMediaModels.swift",
    "EagleCore/Media/EagleCustomMediaDiskStore.swift",
    "EagleCore/Networking/EagleBoundedDownloadedData.swift",
    "EagleCore/Wallpapers/EagleWallpaperCollection.swift",
    "EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift",
    "EagleCore/PosterBoard/EaglePosterBoardAccess.swift",
    "EagleCore/Passcode/EaglePasscodeGalleryPayload.swift",
    "EagleCore/Passcode/EaglePasscodeGalleryCatalog.swift",
    "EagleCore/Passcode/EaglePasscodeGalleryModels.swift",
    "EagleCore/Passcode/EaglePasscodeTargets.swift",
    "EagleCore/Passcode/EaglePasscodeTelephonyCache.swift",
    "EagleCore/Passcode/EaglePasscodeImportedImages.swift",
    "EagleCore/Archives/EagleThemeArchiveExtractor.swift",
    "EagleCore/Passcode/EaglePasscodeDigitFilename.swift",
    "EagleCore/Passcode/EaglePasscodeBackupLocations.swift",
    "EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift",
    "EagleCore/Fonts/EagleFontTargets.swift",
    "EagleCore/Fonts/EagleImportedFontLibrary.swift",
    "EagleCore/Fonts/EagleFontRepositorySettings.swift",
    "EagleCore/SystemColor/EagleSystemColorPatch.swift",
    "EagleCore/SystemColor/EagleSystemColorArchive.swift",
    "EagleCore/Diagnostics/EagleLogSearch.swift",
    "EagleCore/Diagnostics/EaglePrepareDiagnosticBuffer.swift",
    "EagleCore/Diagnostics/EagleExecutableIdentity.swift",
    "EagleCore/Access/EaglePrepareEngine.swift",
    "EagleCore/Access/EaglePrepareAttemptJournal.swift",
    "EagleCore/Access/EagleVFSReadAccess.swift",
    "EagleCore/Access/EagleVFSWriteAccess.swift",
    "EagleCore/Access/EagleVFSOperationGate.swift",
    "EagleCore/Access/EagleSandboxFileAccess.swift",
    "EagleCore/Access/EagleSandboxTokenAccess.swift",
    "EagleCore/Access/EagleKernelPrimitiveAccess.swift",
    "EagleCore/Access/EagleAPFSOwnershipAccess.swift",
    "EagleCore/Access/EagleFilePermissionsAccess.swift",
    "EagleCore/Access/EagleLiveIconAccess.swift",
    "EagleCore/Access/EagleIconCacheAccess.swift",
    "EagleCore/Access/EagleRemoteCallAdmission.swift",
    "EagleCore/Access/EagleRemoteCallSafetyState.swift",
    "EagleCore/AuraStudio/EagleAuraStudioProgressSchedule.swift",
    "EagleCore/AuraStudio/EagleAuraStudioRequestCapture.swift",
    "EagleCore/AuraStudio/EagleAuraStudioResultConsumption.swift",
    "EagleCore/AuraStudio/EagleAuraStudioStepProgress.swift",
    "EagleCore/AuraStudio/EagleAuraStudioStepFlow.swift",
    "EagleCore/AuraStudio/EagleAuraStudioSessionAdmission.swift",
    "EagleCore/AuraStudio/EagleAuraStudioResultAdmission.swift",
    "EagleCore/AuraStudio/EagleAuraStudioRequestPreparation.swift",
    "EagleCore/Gallery/EagleGalleryPosition.swift",
    "EagleCore/AuraStudio/EagleAuraStudioRequestAdmission.swift",
    "EagleCore/AuraStudio/EagleAuraStudioApplyGate.swift",
    "EagleCore/AuraStudio/EagleAuraStudioNativeContract.swift",
    "EagleCore/AuraStudio/EagleAuraStudioDisplayGeometry.swift",
    "EagleCore/AuraStudio/EagleAuraStudioMode.swift",
    "EagleCore/AuraStudio/EagleAuraStudioModePolicy.swift",
    "EagleCore/AuraStudio/EagleAuraStudioDraftModes.swift",
    "EagleCore/AuraStudio/EagleAuraStudioColors.swift",
    "EagleCore/AuraStudio/EagleAuraStudioProfileState.swift",
    "EagleCore/AuraStudio/EagleAuraStudioProfileStatus.swift",
    "EagleCore/AuraStudio/EagleAuraStudioReconciliation.swift",
    "EagleCore/AuraStudio/EagleAuraStudioEntryFlow.swift",
    "EagleCore/AuraStudio/EagleAuraStudioOperationUI.swift",
    "EagleCore/AuraStudio/EagleAuraStudioResultFeedback.swift",
    "EagleCore/AuraStudio/EagleAuraStudioCompletion.swift",
    "EagleCore/AuraStudio/EagleAuraStudioPreflightFailure.swift",
    "EagleCore/AuraStudio/EagleAuraStudioVerifiedRollback.swift",
    "EagleCore/AuraStudio/EagleAuraStudioUnverifiedFailure.swift",
    "EagleCore/AuraStudio/EagleAuraStudioDiagnosticsReport.swift",
    "EagleCore/AuraStudio/EagleAuraStudioOperationPlan.swift",
    "EagleCore/AuraStudio/EagleAuraStudioPreview.swift",
    "EagleCore/AuraStudio/EagleAuraStudioCapability.swift",
    "EagleCore/AuraStudio/EagleAuraStudioTarget.swift",
    "EagleCore/AuraStudio/EagleAuraStudioDiagnosticsPresentation.swift",
    "EagleCore/AuraStudio/EagleAuraStudioDiagnosticLog.swift",
    "EagleCore/AuraStudio/EagleAuraStudioColorPresentation.swift",
    "EagleCore/IslandGallery/EagleIslandGalleryCatalog.swift",
    "EagleCore/IslandGallery/EagleIslandArtworkGeometry.swift",
    "EagleCore/IslandGallery/EagleIslandGalleryFilter.swift",
    "EagleCore/IslandGallery/EagleIslandGalleryFavorites.swift",
    "EagleCore/IslandGallery/EagleIslandGallerySelection.swift",
    "EagleCore/IslandGallery/EagleIslandGalleryCollection.swift",
    "EagleCore/IslandGallery/EagleIslandGalleryRecovery.swift",
    "EagleCore/IslandGallery/EagleIslandGalleryLoadFlow.swift",
    "EagleCore/IslandGallery/EagleIslandGalleryActionFlow.swift",
    "EagleCore/Features/EagleReleaseChannelPolicy.swift",
    "EagleCore/Features/EagleCompatibilityFeatures.swift",
    "EagleCore/Features/EagleSpringBoardEffectIdentity.swift",
    "EagleCore/Home/EagleHomeToolRoute.swift",
    "EagleCore/Gallery/EagleGalleryNewsRecord.swift",
    "EagleCore/Localization/EagleLocalization.swift",
    "EagleCore/Likes/EagleLikeMutationCoordinator.swift",
    "EagleCore/Preferences/EaglePreferenceKeys.swift",
    "EagleCore/Preferences/EaglePreferenceTypes.swift",
    "EagleCore/Files/EagleFileItem.swift",
    "EagleCore/Files/EagleFileInformation.swift",
    "EagleCore/Files/EagleFileModels.swift",
    "EagleCore/Files/EagleFileBrowserReadReservation.swift",
    "EagleCore/Files/EagleFileContent.swift",
    "EagleCore/Files/EagleFileEditor.swift",
    "EagleCore/Files/EagleFileCollection.swift",
    "EagleCore/Styles/EagleCompleteStyleCatalog.swift",
    "EagleCore/Styles/EagleCompleteStylePreviewStatus.swift",
    "EagleCore/Styles/EagleCompleteStyleResult.swift",
    "EagleCore/Styles/EagleStyleRecoverySnapshot.swift",
    "EagleCore/Styles/EagleComposerIntensity.swift",
    "EagleCore/Styles/EagleSavedComposition.swift",
    "EagleCore/Archives/EagleZIPArchive.swift",
    "EagleCore/Wallpapers/EagleTendiesPackage.swift",
    "EagleCore/Wallpapers/EagleWallpaper.swift",
    "EagleCore/Wallpapers/EagleWallpaperCatalog.swift",
    "EagleCore/Wallpapers/EagleWallpaperError.swift",
    "EagleCore/Wallpapers/EagleWallpaperFavorites.swift",
    "EagleCore/DockGallery/EagleDockGalleryTheme.swift",
    "EagleCore/DockGallery/EagleDockGalleryBuiltInTheme.swift",
    "EagleCore/DockGallery/EagleDockGalleryCore.swift",
    "EagleCore/DockGallery/EagleDockGalleryApplyFlow.swift",
    "EagleCore/DockGallery/EagleDockGalleryBuiltInApplyFlow.swift",
    "EagleCore/DockGallery/EagleDockGalleryRestoreFlow.swift",
    "EagleCore/DockGallery/EagleDockGalleryPackageInventory.swift",
    "EagleCore/DockGallery/EagleDockGalleryPackageValidation.swift",
    "EagleCore/DockGallery/EagleDockGalleryFrameDimensions.swift",
    "EagleCore/DockGallery/EagleDockGalleryCatalog.swift",
    "EagleCore/DockGallery/EagleDockGalleryCatalogResponse.swift",
    "EagleCore/DockGallery/EagleDockGalleryCatalogLoader.swift",
    "EagleCore/DockGallery/EagleDockGalleryPackageDownloader.swift",
    "EagleCore/DockGallery/EagleDockGalleryPackageArchive.swift",
    "EagleCore/DockGallery/EagleDockGalleryCacheDirectory.swift",
    "EagleCore/DockGallery/EagleDockGalleryCachedFrames.swift",
    "EagleCore/DockGallery/EagleDockGalleryStagingDirectory.swift",
    "EagleCore/DockGallery/EagleDockGalleryFrameWriter.swift",
    "EagleCore/DockGallery/EagleDockGalleryCacheCommit.swift",
    "EagleCore/DockGallery/EagleDockGalleryMediaFilter.swift",
    "EagleCore/DockGallery/EagleDockGalleryFavorites.swift",
    "EagleCore/DockGallery/EagleDockGalleryCollection.swift",
    "EagleCore/DockGallery/EagleDockGallerySelection.swift",
    "EagleCore/DockGallery/EagleDockGalleryVisitOrder.swift",
    "EagleCore/DockGallery/EagleDockGallerySelectionMemory.swift",
    "EagleCore/DockGallery/EagleDockGallerySession.swift",
    "EagleCore/DockGallery/EagleDockGallerySynchronization.swift",
    "EagleCore/DockGallery/EagleDockGalleryInteractions.swift",
    "EagleCore/DockGallery/EagleDockGalleryLifecycle.swift",
    "EagleCore/DockGallery/EagleDockGalleryStoredSelection.swift",
    "EagleCore/DockGallery/EagleDockGalleryPreviewReadiness.swift",
)))
APP_ADAPTER_RELATIVE_PATHS = tuple(map(app_source_path, (
    "EagleAdapters/Media/EagleCustomMediaFramePackage.swift",
    "EagleAdapters/Media/EagleCustomMediaImport.swift",
    "EagleAdapters/Media/EagleCustomMediaLibrary.swift",
    "EagleAdapters/Preferences/EagleUtilityPreferences.swift",
    "EagleAdapters/Diagnostics/EagleLogFiles.swift",
    "EagleAdapters/Home/EagleReleaseNews.swift",
    "EagleAdapters/Files/EagleFileNavigation.swift",
    "EagleAdapters/Files/EagleFileClipboard.swift",
    "EagleAdapters/Files/EagleFileDocument.swift",
    "EagleAdapters/Files/EagleFileMetadata.swift",
    "EagleAdapters/Files/EagleFilePreviewResources.swift",
    "EagleAdapters/Files/EagleFilePreviewLoader.swift",
    "EagleAdapters/Files/EagleFileImagePreviewDecoder.swift",
    "EagleAdapters/Files/EagleFileReader.swift",
    "EagleAdapters/Files/EagleFileContentAccess.swift",
    "EagleAdapters/Files/EagleFilePaths.swift",
    "EagleAdapters/Files/EagleFileStagingDirectory.swift",
    "EagleAdapters/Files/EagleLocalFileAttributes.swift",
    "EagleAdapters/Files/EagleLocalFileChanges.swift",
    "EagleAdapters/Files/EagleLocalFileCopy.swift",
    "EagleAdapters/IconThemes/EagleIconFileAccess.swift",
    "EagleAdapters/IconThemes/EagleIconBackupFiles.swift",
    "EagleAdapters/IconThemes/EagleIconThemeCatalog.swift",
    "EagleAdapters/IconThemes/EagleIconThemeImagePolicy.swift",
    "EagleAdapters/IconThemes/EagleIconThemeDirectoryPublisher.swift",
    "EagleAdapters/IconThemes/EagleIconThemePreferences.swift",
    "EagleAdapters/Files/EagleSandboxDirectoryListing.swift",
    "EagleAdapters/Files/EagleApplicationNames.swift",
    "EagleAdapters/Preferences/EaglePreferenceMigration.swift",
    "EagleAdapters/Access/EagleSandboxFileWriter.swift",
    "EagleAdapters/Access/EagleDarkSwordSandboxTokens.swift",
    "EagleAdapters/Access/EagleRemoteApplicationEffects.swift",
    "EagleAdapters/Access/EagleRemoteCallSessionValidator.swift",
    "EagleAdapters/Access/EagleRemoteCallHandoff.swift",
    "EagleAdapters/Access/EagleRemoteCallFactory.swift",
    "EagleAdapters/Access/EagleRemoteMarketplaceEffects.swift",
    "EagleAdapters/Access/EagleRemoteSpringBoardEffects.swift",
    "EagleAdapters/Access/EagleAuraStudioAccess.swift",
    "EagleAdapters/Access/EagleBatteryAuraAccess.swift",
    "EagleAdapters/Access/EagleDockGalleryExecutor.swift",
    "EagleAdapters/Access/EagleHomeAppearanceAccess.swift",
    "EagleAdapters/Access/EagleIslandGalleryExecutor.swift",
    "EagleAdapters/Access/EagleRemoteCallSessionStore.swift",
    "EagleAdapters/Access/EagleRemoteCallDaemonCoordinator.swift",
    "EagleAdapters/Access/EagleRemoteCallTeardownCoordinator.swift",
    "EagleAdapters/Access/EagleRemoteCallSetupCoordinator.swift",
    "EagleAdapters/Access/EagleRemoteCallFreshSessionCoordinator.swift",
    "EagleAdapters/Access/EagleRemoteCallExclusiveCoordinator.swift",
    "EagleAdapters/Access/EagleRemoteCallSafetyCoordinator.swift",
    "EagleAdapters/Access/EagleRemoteCallBackgroundCoordinator.swift",
    "EagleAdapters/Access/EagleRemoteBackgroundTasks.swift",
    "EagleAdapters/Access/EaglePrepareEngineRegistry.swift",
    "EagleAdapters/Access/EaglePrepareRunCoordinator.swift",
    "EagleAdapters/Access/EaglePrepareStartCoordinator.swift",
    "EagleAdapters/Access/EaglePrepareSubsystemCoordinator.swift",
    "EagleAdapters/Access/EagleDarkSwordAPFSOwnership.swift",
    "EagleAdapters/Access/EagleDarkSwordFilePermissions.swift",
    "EagleAdapters/Access/EagleDarkSwordLiveIconAccess.swift",
    "EagleAdapters/Access/EagleSystemIconCacheAccess.swift",
    "EagleAdapters/Access/EagleDarkSwordPrepareEngine.swift",
    "views/new/EagleTouchPoint.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioProgressScheduler.swift",
    "EagleAdapters/Gallery/EagleGalleryPositionStorage.swift",
    "EagleAdapters/Gallery/EagleNewItems.swift",
    "EagleAdapters/Styles/EagleActiveStyleStorage.swift",
    "EagleAdapters/Styles/EagleStyleWallpaperPathStorage.swift",
    "EagleAdapters/Styles/EagleStylePasscodeMutationJournal.swift",
    "EagleAdapters/Styles/EagleStyleResourceCache.swift",
    "EagleAdapters/Styles/EagleStyleRecoveryFileReader.swift",
    "EagleAdapters/Styles/EagleStyleRecoveryStorage.swift",
    "EagleAdapters/Styles/EagleCompositionRenderer.swift",
    "EagleAdapters/Styles/EagleCompositionStore.swift",
    "EagleAdapters/Styles/EagleComposerAnalysis.swift",
    "EagleAdapters/Styles/EagleComposerDepthRenderer.swift",
    "EagleAdapters/Styles/EagleComposerFocusAnalyzer.swift",
    "EagleAdapters/Styles/EagleComposerMediaImport.swift",
    "EagleAdapters/Styles/EagleComposerPaletteExtractor.swift",
    "EagleAdapters/Styles/EagleComposerRenderCoordinator.swift",
    "EagleAdapters/Styles/EagleComposerFrameBatch.swift",
    "EagleAdapters/Styles/EagleComposerVideo.swift",
    "EagleAdapters/Appearance/EagleApplyButtonStyle.swift",
    "EagleAdapters/Appearance/EagleVisualTheme.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioDisplayMetrics.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioAccessNote.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioSurfacePicker.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioApplyButton.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioRestoreButton.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioColorBinding.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioButtonStyles.swift",
    "EagleAdapters/AuraStudio/EagleAuraStudioPreviewStyles.swift",
    "EagleAdapters/IslandGallery/EagleIslandGalleryCatalogLoader.swift",
    "EagleAdapters/IslandGallery/EagleIslandGalleryPackage.swift",
    "EagleAdapters/Fonts/EagleFontRepositoryTransport.swift",
    "EagleAdapters/Fonts/EagleBundledFontCatalog.swift",
    "EagleAdapters/Passcode/EaglePasscodeGalleryTransport.swift",
    "EagleAdapters/Wallpapers/EagleWallpaperGalleryTransport.swift",
    "EagleAdapters/Diagnostics/EagleDiagnosticDelivery.swift",
    "EagleAdapters/Diagnostics/EagleLogHistory.swift",
    "EagleAdapters/DockGallery/EagleDockGalleryFrameImage.swift",
    "EagleAdapters/DockGallery/EagleDockGalleryFrameReceipt.swift",
    "EagleAdapters/DockGallery/EagleDockGalleryPackagePreparer.swift",
    "EagleAdapters/DockGallery/EagleDockGalleryPackageCache.swift",
    "EagleAdapters/DockGallery/EagleDockGalleryPackagePreparation.swift",
    "EagleAdapters/DockGallery/EagleDockGalleryStore.swift",
    "EagleAdapters/EagleRemoteMediaLoader.swift",
    "EagleAdapters/EagleRemoteMediaPreview.swift",
)))
APP_SERVICE_RELATIVE_PATHS = tuple(map(app_source_path, (
    "EagleServices/Wallet/EagleWalletThemeCatalog.swift",
    "EagleServices/Wallet/EagleWalletThemeSelection.swift",
    "EagleServices/Wallet/EagleCardThemeStore.swift",
    "EagleServices/Files/EagleDirectoryStore.swift",
    "EagleServices/Files/EagleDirectoryListingSource.swift",
    "EagleServices/Files/EagleFileBrowserReadWorker.swift",
    "EagleServices/Files/EagleFileBrowserContentAccess.swift",
    "EagleServices/Files/EagleFileBrowserReadServices.swift",
    "EagleServices/Files/EagleFileContentServices.swift",
    "EagleServices/Files/EagleFilePermissionsServices.swift",
    "EagleServices/Files/EagleIconFileServices.swift",
    "EagleServices/IconThemes/EagleIconRuntimeAccess.swift",
    "EagleServices/IconThemes/EagleIconRuntimeServices.swift",
    "EagleServices/IconThemes/EagleLiveIconServices.swift",
    "EagleServices/IconThemes/EagleIconCacheServices.swift",
    "EagleServices/Wallpapers/EagleWallpaperShareService.swift",
    "EagleServices/Wallpapers/EagleWallpaperMovie.swift",
    "EagleServices/Wallpapers/EaglePosterBoardWriter.swift",
    "EagleServices/Wallpapers/EagleWallpaperBuilder.swift",
    "EagleServices/Wallpapers/EagleAnimatedWallpaperInstaller.swift",
    "EagleServices/Wallpapers/EaglePosterBoardDiagnosticService.swift",
    "EagleServices/Wallpapers/EagleTendiesInstaller.swift",
    "EagleServices/Wallpapers/EagleWallpaperGalleryAccess.swift",
    "EagleServices/Wallpapers/EagleWallpaperGalleryStore.swift",
    "EagleServices/System/EagleToolsAccess.swift",
    "EagleServices/Apps/EagleThreeAppAccess.swift",
    "EagleServices/Files/EagleDirtyZeroAccess.swift",
    "EagleServices/Apps/EagleAppDecryptAccess.swift",
    "EagleServices/Apps/EagleJITAppDiscovery.swift",
    "EagleServices/SpringBoard/EagleSpringBoardCustomizerAccess.swift",
    "EagleServices/Files/EagleFileManagerAccess.swift",
    "EagleServices/Passcode/EaglePasscodeGalleryStore.swift",
    "EagleServices/Passcode/EaglePasscodePackageImporter.swift",
    "EagleServices/Passcode/EaglePasscodeThemeManager.swift",
    "EagleServices/Fonts/EagleFontAccess.swift",
    "EagleServices/Fonts/EagleFontRepositoryStore.swift",
    "EagleServices/Files/EagleWhitelistWriter.swift",
    "EagleServices/Files/EagleWhitelistDocument.swift",
    "EagleServices/Files/EagleWhitelistAccess.swift",
    "EagleServices/Files/EagleVarCleanDiscovery.swift",
    "EagleServices/Files/EagleVarCleanDeletion.swift",
    "EagleServices/Files/EagleVarCleanAccess.swift",
    "EagleServices/Files/EagleCustomOverwriteAccess.swift",
    "EagleServices/Files/EagleCustomOverwriteFiles.swift",
    "EagleServices/System/EagleSystemColorAccess.swift",
    "EagleServices/System/EagleScreenTimeSettingsAccess.swift",
    "EagleServices/System/EagleOTASettingsAccess.swift",
    "EagleServices/Preferences/EagleHiddenIconsAccess.swift",
    "EagleServices/Wallet/EagleWalletCardBackupService.swift",
    "EagleServices/Wallet/EagleWalletPassDocument.swift",
    "EagleServices/Wallet/EagleWalletCardAccess.swift",
    "EagleServices/Wallet/EagleWalletCardFileAccess.swift",
    "EagleServices/Wallet/EagleWalletCardSafety.swift",
    "EagleServices/Wallet/EagleWalletCardDiscovery.swift",
    "EagleServices/Preferences/EagleLiquidGlassDocumentStore.swift",
    "EagleServices/Preferences/EagleLiquidGlassAccess.swift",
    "EagleServices/Preferences/EagleMobileGestaltDocumentStore.swift",
    "EagleServices/Preferences/EagleMobileGestaltAccess.swift",
    "EagleServices/Preferences/EaglePropertyListService.swift",
    "EagleServices/Wallpapers/EaglePocketPosterHelper.swift",
    "config/EagleGalleryServices.swift",
    "config/EagleAppDiagnostics.swift",
    "EagleServices/Diagnostics/EagleDiagnosticLogger.swift",
    "EagleServices/Passcode/EaglePasscodeFileAccess.swift",
    "EagleServices/Passcode/EaglePasscodeScreenAccess.swift",
)))
APP_VALIDATION_RELATIVE_PATHS = APP_CORE_RELATIVE_PATHS + APP_ADAPTER_RELATIVE_PATHS + APP_SERVICE_RELATIVE_PATHS

PROJECT_RELATIVE_PATH = "Eagle.xcodeproj/project.pbxproj"
APPLICATION_PRODUCT_TYPE = "com.apple.product-type.application"


def _repository_root(repo: Path) -> Path:
    repo = Path(repo).absolute()
    if repo.is_symlink():
        raise ValueError(f"Repository root must not be a symbolic link: {repo}")
    try:
        resolved = repo.resolve(strict=True)
    except OSError as error:
        raise ValueError(f"Repository root is unavailable: {repo}") from error
    if not resolved.is_dir():
        raise ValueError(f"Repository root is not a directory: {repo}")
    return resolved


def _regular_relative_file(repo: Path, relative: str) -> Path:
    """Check metadata without opening any source file."""
    parts = PurePosixPath(relative).parts
    if not parts or relative.startswith("/") or any(part in (".", "..") for part in parts):
        raise ValueError(f"Unsupported repository-relative source path: {relative}")
    current = repo
    for index, part in enumerate(parts):
        current = current / part
        try:
            metadata = current.lstat()
        except OSError as error:
            raise ValueError(f"Required file or parent is missing: {relative}") from error
        if stat.S_ISLNK(metadata.st_mode):
            raise ValueError(f"Required file or parent is a symbolic link: {relative}")
        if index < len(parts) - 1:
            if not stat.S_ISDIR(metadata.st_mode):
                raise ValueError(f"Required source parent is not a directory: {relative}")
        elif not stat.S_ISREG(metadata.st_mode):
            raise ValueError(f"Required source is not a regular file: {relative}")
    try:
        current.resolve(strict=True).relative_to(repo)
    except (OSError, ValueError) as error:
        raise ValueError(f"Required source escapes the repository: {relative}") from error
    return current


def load_project(repo: Path) -> dict:
    """Read the OpenStep project through macOS's read-only plist converter."""
    root = _repository_root(repo)
    project_file = _regular_relative_file(root, PROJECT_RELATIVE_PATH)
    try:
        converted = subprocess.run(
            ["/usr/bin/plutil", "-convert", "json", "-o", "-", str(project_file)],
            check=False,
            capture_output=True,
            text=True,
            timeout=55,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise ValueError("Project metadata conversion is unavailable or timed out") from error
    if converted.returncode:
        detail = converted.stderr.strip() or converted.stdout.strip()
        raise ValueError(f"Project metadata could not be parsed: {detail}")
    try:
        project = json.loads(converted.stdout)
    except json.JSONDecodeError as error:
        raise ValueError("Project metadata conversion returned invalid JSON") from error
    if not isinstance(project, dict):
        raise ValueError("Project metadata must be a dictionary")
    return project


def _object(objects: dict, reference: object, expected: str | tuple[str, ...], label: str) -> dict:
    if not isinstance(reference, str) or reference not in objects:
        raise ValueError(f"Missing or dangling {label} reference")
    value = objects[reference]
    kinds = (expected,) if isinstance(expected, str) else expected
    if not isinstance(value, dict) or value.get("isa") not in kinds:
        raise ValueError(f"Unsupported {label} object type")
    return value


def _references(value: object, label: str, *, allow_empty: bool = False) -> list[str]:
    if not isinstance(value, list) or any(not isinstance(item, str) for item in value):
        raise ValueError(f"Unsupported {label} reference list")
    if not value and not allow_empty:
        raise ValueError(f"Missing {label} references")
    if len(value) != len(set(value)):
        raise ValueError(f"Duplicate {label} references")
    return value


def _configurations(objects: dict, owner: dict, label: str) -> list[dict]:
    config_list = _object(
        objects, owner.get("buildConfigurationList"), "XCConfigurationList", f"{label} configuration list"
    )
    references = _references(config_list.get("buildConfigurations"), f"{label} configuration")
    summaries = []
    names = set()
    summary_settings = (
        "SWIFT_VERSION",
        "SWIFT_DEFAULT_ACTOR_ISOLATION",
        "SWIFT_APPROACHABLE_CONCURRENCY",
        "SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY",
        "SWIFT_OPTIMIZATION_LEVEL",
        "SWIFT_COMPILATION_MODE",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS",
        "IPHONEOS_DEPLOYMENT_TARGET",
    )
    for reference in references:
        config = _object(objects, reference, "XCBuildConfiguration", f"{label} configuration")
        name = config.get("name")
        if not isinstance(name, str) or not name or name in names:
            raise ValueError(f"Missing or duplicate {label} configuration name")
        names.add(name)
        if "baseConfigurationReference" in config:
            raise ValueError(f"Unsupported external configuration in {label} {name}")
        settings = config.get("buildSettings")
        if not isinstance(settings, dict):
            raise ValueError(f"Unsupported build settings in {label} {name}")
        for key in settings:
            if not isinstance(key, str):
                raise ValueError(f"Unsupported build setting key in {label} {name}")
            if key.split("[", 1)[0] in ("EXCLUDED_SOURCE_FILE_NAMES", "INCLUDED_SOURCE_FILE_NAMES"):
                raise ValueError(f"Unsupported source inclusion or exclusion setting in {label} {name}: {key}")
        summary = {"name": name}
        summary.update({key: settings[key] for key in summary_settings if key in settings})
        summaries.append(summary)
    return summaries


def _exception_path(value: object) -> PurePosixPath:
    if not isinstance(value, str) or not value:
        raise ValueError("Unsupported empty membership exception path")
    if any(character in value for character in "*?[]$\\"):
        raise ValueError(f"Unsupported membership exception pattern: {value}")
    parts = value.rstrip("/").split("/")
    if any(part in ("", ".", "..") for part in parts):
        raise ValueError(f"Unsupported membership exception path: {value}")
    return PurePosixPath(*parts)


def inspect_membership(project: dict, repo: Path) -> dict:
    """Verify the approved files' synchronized membership, without building."""
    if not isinstance(project, dict) or not isinstance(project.get("objects"), dict):
        raise ValueError("Project metadata is missing its object dictionary")
    objects = project["objects"]
    project_object = _object(objects, project.get("rootObject"), "PBXProject", "project root")
    if project_object.get("projectDirPath", "") or project_object.get("projectRoot", ""):
        raise ValueError("Unsupported external project root or directory")
    main_group = _object(objects, project_object.get("mainGroup"), "PBXGroup", "main group")
    if main_group.get("sourceTree") != "<group>" or main_group.get("path", ""):
        raise ValueError("Unsupported main group source tree or path")
    children = _references(main_group.get("children"), "main group child")
    target_references = _references(project_object.get("targets"), "project target")
    applications = []
    for reference in target_references:
        target = _object(
            objects, reference, ("PBXNativeTarget", "PBXAggregateTarget", "PBXLegacyTarget"), "project target"
        )
        if target.get("productType") == APPLICATION_PRODUCT_TYPE:
            if target.get("isa") != "PBXNativeTarget":
                raise ValueError("Unsupported application target object type")
            applications.append((reference, target))
    if len(applications) != 1:
        raise ValueError(f"Expected exactly one application target, found {len(applications)}")
    target_reference, target = applications[0]
    if not isinstance(target.get("name"), str) or not target["name"]:
        raise ValueError("Application target is missing its name")
    product = _object(objects, target.get("productReference"), "PBXFileReference", "application product")
    if product.get("sourceTree") != "BUILT_PRODUCTS_DIR" or not isinstance(product.get("path"), str):
        raise ValueError("Unsupported application product reference")
    roots = _references(target.get("fileSystemSynchronizedGroups"), "attached synchronized root")
    if len(roots) != 1:
        raise ValueError("Unsupported multiple attached synchronized roots")
    root_reference = roots[0]
    synchronized_root = _object(
        objects, root_reference, "PBXFileSystemSynchronizedRootGroup", "synchronized root"
    )
    if root_reference not in children:
        raise ValueError("Synchronized root is detached from the main group")
    if synchronized_root.get("path") != APP_SOURCE_DIRECTORY or synchronized_root.get("sourceTree") != "<group>":
        raise ValueError(f"Unsupported synchronized root path or source tree; expected {APP_SOURCE_DIRECTORY}")
    supported_root_keys = {"isa", "path", "sourceTree", "exceptions", "name"}
    unexpected_root_keys = set(synchronized_root) - supported_root_keys
    if unexpected_root_keys:
        raise ValueError(f"Unsupported synchronized root metadata: {sorted(unexpected_root_keys)}")

    phases = _references(target.get("buildPhases"), "application build phase")
    source_phases = []
    for reference in phases:
        phase = objects.get(reference)
        if not isinstance(phase, dict) or not isinstance(phase.get("isa"), str):
            raise ValueError("Missing or dangling application build phase reference")
        if phase["isa"] == "PBXSourcesBuildPhase":
            source_phases.append(phase)
    if len(source_phases) != 1:
        raise ValueError("Expected exactly one application sources build phase")
    source_phase = source_phases[0]
    if source_phase.get("files") != []:
        raise ValueError("Unsupported explicit application source build entries")
    if str(source_phase.get("buildActionMask")) != "2147483647" or str(
        source_phase.get("runOnlyForDeploymentPostprocessing")
    ) != "0":
        raise ValueError("Unsupported application sources build phase activation")
    if target.get("buildRules") != []:
        raise ValueError("Unsupported application source build rules")

    relative_sources = [PurePosixPath(path).relative_to(APP_SOURCE_DIRECTORY) for path in APP_VALIDATION_RELATIVE_PATHS]
    exceptions = _references(synchronized_root.get("exceptions", []), "membership exception", allow_empty=True)
    for reference in exceptions:
        exception = _object(
            objects, reference, "PBXFileSystemSynchronizedBuildFileExceptionSet", "membership exception"
        )
        if set(exception) - {"isa", "target", "membershipExceptions"}:
            raise ValueError("Unsupported membership exception metadata")
        if exception.get("target") != target_reference:
            raise ValueError("Unsupported membership exception target")
        memberships = exception.get("membershipExceptions")
        if not isinstance(memberships, list):
            raise ValueError("Unsupported membership exception paths")
        for membership in memberships:
            excluded_path = _exception_path(membership)
            for source in relative_sources:
                if source == excluded_path or excluded_path in source.parents:
                    raise ValueError(f"Required validation source is excluded: {source} by {membership}")

    configurations = {
        "project": _configurations(objects, project_object, "project"),
        "target": _configurations(objects, target, "target"),
    }
    if {item["name"] for item in configurations["project"]} != {
        item["name"] for item in configurations["target"]
    }:
        raise ValueError("Project and application configuration names differ")
    root = _repository_root(repo)
    for relative in APP_VALIDATION_RELATIVE_PATHS:
        _regular_relative_file(root, relative)
    return {
        "target_name": target["name"],
        "product_path": product["path"],
        "synchronized_root": synchronized_root["path"],
        "core_count": len(APP_CORE_RELATIVE_PATHS),
        "adapter_count": len(APP_ADAPTER_RELATIVE_PATHS),
        "service_count": len(APP_SERVICE_RELATIVE_PATHS),
        "source_count": len(APP_VALIDATION_RELATIVE_PATHS),
        "source_paths": list(APP_VALIDATION_RELATIVE_PATHS),
        "configurations": configurations,
    }


def _negative_regressions(project: dict, repo: Path) -> int:
    """Mutate deep copies and temporary empty files, never checkout sources."""
    project = copy.deepcopy(project)
    objects = project["objects"]
    project_reference = project["rootObject"]
    project_object = objects[project_reference]
    target_reference = next(
        reference for reference in project_object["targets"]
        if objects[reference].get("productType") == APPLICATION_PRODUCT_TYPE
    )
    target = objects[target_reference]
    root_reference = target["fileSystemSynchronizedGroups"][0]
    if not objects[root_reference].get("exceptions"):
        # A valid synchronized root can have no exceptions. Add an inert
        # exception only to the in-memory regression fixture in that case.
        fixture_exception = "REGRESSION_EMPTY_EXCEPTION"
        objects[fixture_exception] = {
            "isa": "PBXFileSystemSynchronizedBuildFileExceptionSet",
            "target": target_reference,
            "membershipExceptions": [],
        }
        objects[root_reference]["exceptions"] = [fixture_exception]
    exception_reference = objects[root_reference]["exceptions"][0]
    target_configuration_list = target["buildConfigurationList"]
    target_configuration = objects[target_configuration_list]["buildConfigurations"][0]
    project_configuration_list = project_object["buildConfigurationList"]
    project_configuration = objects[project_configuration_list]["buildConfigurations"][0]
    main_group_reference = project_object["mainGroup"]
    source_phase_reference = next(
        reference for reference in target["buildPhases"] if objects[reference]["isa"] == "PBXSourcesBuildPhase"
    )
    cache_commit = app_source_path("EagleCore/DockGallery/EagleDockGalleryCacheCommit.swift")
    assert APP_CORE_RELATIVE_PATHS.count(cache_commit) == 1
    source_exception = str(PurePosixPath(cache_commit).relative_to(APP_SOURCE_DIRECTORY))
    remove = object()

    def expect_failure(label: str, fixture: dict, fixture_repo: Path, expected: str) -> None:
        try:
            inspect_membership(fixture, fixture_repo)
        except ValueError as error:
            if expected not in str(error):
                raise AssertionError(f"{label}: unexpected failure: {error}") from error
        else:
            raise AssertionError(f"{label}: invalid membership was accepted")

    cases = (
        ("detached target root", ("objects", target_reference, "fileSystemSynchronizedGroups"), [], "Missing attached"),
        ("detached main group root", ("objects", main_group_reference, "children"),
         [reference for reference in objects[main_group_reference]["children"] if reference != root_reference], "detached"),
        ("changed root path", ("objects", root_reference, "path"), "unexpected-source-root", "root path"),
        ("source membership exception", ("objects", exception_reference, "membershipExceptions"), [source_exception], "source is excluded"),
        ("directory membership exception", ("objects", exception_reference, "membershipExceptions"), ["EagleCore/DockGallery"], "source is excluded"),
        ("core membership exception", ("objects", exception_reference, "membershipExceptions"), ["EagleCore"], "source is excluded"),
        ("adapter directory membership exception", ("objects", exception_reference, "membershipExceptions"), ["EagleAdapters/DockGallery"], "source is excluded"),
        ("adapter membership exception", ("objects", exception_reference, "membershipExceptions"), ["EagleAdapters"], "source is excluded"),
        ("missing exception object", ("objects", exception_reference), remove, "dangling membership exception"),
        ("dangling target configuration", ("objects", target_configuration_list, "buildConfigurations"), ["MISSING_CONFIGURATION"], "dangling target configuration"),
        ("dangling project configuration", ("objects", project_configuration_list, "buildConfigurations"), ["MISSING_CONFIGURATION"], "dangling project configuration"),
        ("external target configuration", ("objects", target_configuration, "baseConfigurationReference"), "EXTERNAL_CONFIG", "external configuration"),
        ("external project configuration", ("objects", project_configuration, "baseConfigurationReference"), "EXTERNAL_CONFIG", "external configuration"),
        ("conditional target exclusion", ("objects", target_configuration, "buildSettings", "EXCLUDED_SOURCE_FILE_NAMES[sdk=iphonesimulator*]"), "Eagle*", "inclusion or exclusion"),
        ("conditional project inclusion", ("objects", project_configuration, "buildSettings", "INCLUDED_SOURCE_FILE_NAMES[arch=arm64]"), "Other.swift", "inclusion or exclusion"),
        ("unsupported explicit file types", ("objects", root_reference, "explicitFileTypes"), {source_exception: "text"}, "root metadata"),
        ("unsupported explicit folders", ("objects", root_reference, "explicitFolders"), ["EagleCore"], "root metadata"),
        ("unsupported exception metadata", ("objects", exception_reference, "platformFilters"), ["ios"], "exception metadata"),
        ("unsupported exception pattern", ("objects", exception_reference, "membershipExceptions"), ["EagleCore/*"], "exception pattern"),
        ("wrong exception target", ("objects", exception_reference, "target"), "OTHER_TARGET", "exception target"),
        ("unsupported explicit sources", ("objects", source_phase_reference, "files"), ["EXPLICIT_SOURCE"], "explicit application source"),
        ("inactive source phase", ("objects", source_phase_reference, "runOnlyForDeploymentPostprocessing"), "1", "phase activation"),
        ("unsupported build rules", ("objects", target_reference, "buildRules"), ["CUSTOM_RULE"], "source build rules"),
    )
    for label, path, value, expected in cases:
        fixture = copy.deepcopy(project)
        container = fixture
        for component in path[:-1]:
            container = container[component]
        if value is remove:
            del container[path[-1]]
        else:
            container[path[-1]] = copy.deepcopy(value)
        expect_failure(label, fixture, repo, expected)
    count = len(cases)

    built_in_theme = app_source_path("EagleCore/DockGallery/EagleDockGalleryBuiltInTheme.swift")
    media_filter = app_source_path("EagleCore/DockGallery/EagleDockGalleryMediaFilter.swift")
    favorites = app_source_path("EagleCore/DockGallery/EagleDockGalleryFavorites.swift")
    collection = app_source_path("EagleCore/DockGallery/EagleDockGalleryCollection.swift")
    selection = app_source_path("EagleCore/DockGallery/EagleDockGallerySelection.swift")
    visit_order = app_source_path("EagleCore/DockGallery/EagleDockGalleryVisitOrder.swift")
    selection_memory = app_source_path("EagleCore/DockGallery/EagleDockGallerySelectionMemory.swift")
    session = app_source_path("EagleCore/DockGallery/EagleDockGallerySession.swift")
    apply_flow = app_source_path("EagleCore/DockGallery/EagleDockGalleryApplyFlow.swift")
    builtin_apply_flow = app_source_path("EagleCore/DockGallery/EagleDockGalleryBuiltInApplyFlow.swift")
    restore_flow = app_source_path("EagleCore/DockGallery/EagleDockGalleryRestoreFlow.swift")
    island_catalog = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryCatalog.swift")
    island_filter = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryFilter.swift")
    island_favorites = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryFavorites.swift")
    island_selection = app_source_path("EagleCore/IslandGallery/EagleIslandGallerySelection.swift")
    island_collection = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryCollection.swift")
    island_recovery = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryRecovery.swift")
    island_load = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryLoadFlow.swift")
    island_actions = app_source_path("EagleCore/IslandGallery/EagleIslandGalleryActionFlow.swift")
    aura_mode = app_source_path("EagleCore/AuraStudio/EagleAuraStudioMode.swift")
    aura_policy = app_source_path("EagleCore/AuraStudio/EagleAuraStudioModePolicy.swift")
    aura_drafts = app_source_path("EagleCore/AuraStudio/EagleAuraStudioDraftModes.swift")
    aura_colors = app_source_path("EagleCore/AuraStudio/EagleAuraStudioColors.swift")
    aura_profiles = app_source_path("EagleCore/AuraStudio/EagleAuraStudioProfileState.swift")
    aura_status = app_source_path("EagleCore/AuraStudio/EagleAuraStudioProfileStatus.swift")
    aura_reconciliation = app_source_path("EagleCore/AuraStudio/EagleAuraStudioReconciliation.swift")
    aura_entry = app_source_path("EagleCore/AuraStudio/EagleAuraStudioEntryFlow.swift")
    aura_operation_ui = app_source_path("EagleCore/AuraStudio/EagleAuraStudioOperationUI.swift")
    aura_feedback = app_source_path("EagleCore/AuraStudio/EagleAuraStudioResultFeedback.swift")
    aura_completion = app_source_path("EagleCore/AuraStudio/EagleAuraStudioCompletion.swift")
    aura_preflight = app_source_path("EagleCore/AuraStudio/EagleAuraStudioPreflightFailure.swift")
    aura_rollback = app_source_path("EagleCore/AuraStudio/EagleAuraStudioVerifiedRollback.swift")
    aura_unverified = app_source_path("EagleCore/AuraStudio/EagleAuraStudioUnverifiedFailure.swift")
    aura_report = app_source_path("EagleCore/AuraStudio/EagleAuraStudioDiagnosticsReport.swift")
    aura_plan = app_source_path("EagleCore/AuraStudio/EagleAuraStudioOperationPlan.swift")
    aura_preview = app_source_path("EagleCore/AuraStudio/EagleAuraStudioPreview.swift")
    aura_capability = app_source_path("EagleCore/AuraStudio/EagleAuraStudioCapability.swift")
    aura_target = app_source_path("EagleCore/AuraStudio/EagleAuraStudioTarget.swift")
    aura_diagnostic_text = app_source_path("EagleCore/AuraStudio/EagleAuraStudioDiagnosticsPresentation.swift")
    aura_diagnostic_log = app_source_path("EagleCore/AuraStudio/EagleAuraStudioDiagnosticLog.swift")
    aura_color_presentation = app_source_path("EagleCore/AuraStudio/EagleAuraStudioColorPresentation.swift")
    assert APP_CORE_RELATIVE_PATHS.count(built_in_theme) == 1
    assert APP_CORE_RELATIVE_PATHS.count(media_filter) == 1
    assert APP_CORE_RELATIVE_PATHS.count(favorites) == 1
    assert APP_CORE_RELATIVE_PATHS.count(collection) == 1
    assert APP_CORE_RELATIVE_PATHS.count(selection) == 1
    assert APP_CORE_RELATIVE_PATHS.count(visit_order) == 1
    assert APP_CORE_RELATIVE_PATHS.count(selection_memory) == 1
    assert APP_CORE_RELATIVE_PATHS.count(session) == 1
    assert APP_CORE_RELATIVE_PATHS.count(apply_flow) == 1
    assert APP_CORE_RELATIVE_PATHS.count(builtin_apply_flow) == 1
    assert APP_CORE_RELATIVE_PATHS.count(restore_flow) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_catalog) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_filter) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_favorites) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_selection) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_collection) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_recovery) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_load) == 1
    assert APP_CORE_RELATIVE_PATHS.count(island_actions) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_mode) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_policy) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_drafts) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_colors) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_profiles) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_status) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_reconciliation) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_entry) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_operation_ui) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_feedback) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_completion) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_preflight) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_rollback) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_unverified) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_report) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_plan) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_preview) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_capability) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_target) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_diagnostic_text) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_diagnostic_log) == 1
    assert APP_CORE_RELATIVE_PATHS.count(aura_color_presentation) == 1
    for relative in (*APP_ADAPTER_RELATIVE_PATHS, *APP_SERVICE_RELATIVE_PATHS, built_in_theme, media_filter, favorites, collection, selection, visit_order, selection_memory, session, apply_flow, builtin_apply_flow, restore_flow, island_catalog, island_filter, island_favorites, island_selection, island_collection, island_recovery, island_load, island_actions, aura_mode, aura_policy, aura_drafts, aura_colors, aura_profiles, aura_status, aura_reconciliation, aura_entry, aura_operation_ui, aura_feedback, aura_completion, aura_preflight, aura_rollback, aura_unverified, aura_report, aura_plan, aura_preview, aura_capability, aura_target, aura_diagnostic_text, aura_diagnostic_log, aura_color_presentation,
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioApplyGate.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioNativeContract.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioDisplayGeometry.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioRequestAdmission.swift"),
                     app_source_path("EagleCore/Gallery/EagleGalleryPosition.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioRequestPreparation.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioSessionAdmission.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioResultAdmission.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioStepProgress.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioStepFlow.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioResultConsumption.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioRequestCapture.swift"),
                     app_source_path("EagleCore/AuraStudio/EagleAuraStudioProgressSchedule.swift")):
        fixture = copy.deepcopy(project)
        source_path_exception = str(PurePosixPath(relative).relative_to(APP_SOURCE_DIRECTORY))
        fixture["objects"][exception_reference]["membershipExceptions"] = [source_path_exception]
        expect_failure(f"validation source membership exception: {relative}", fixture, repo, "source is excluded")
        count += 1

    fixture = copy.deepcopy(project)
    duplicate_reference = "REGRESSION_DUPLICATE_APPLICATION"
    fixture["objects"][duplicate_reference] = copy.deepcopy(target)
    fixture["objects"][project_reference]["targets"].append(duplicate_reference)
    expect_failure("multiple application targets", fixture, repo, "exactly one application target")
    count += 1

    with tempfile.TemporaryDirectory(prefix="eagle-core-membership-") as temporary:
        for kind, missing_relative in (
            ("core", cache_commit),
            ("core-built-in-theme", built_in_theme),
            ("core-media-filter", media_filter),
            ("core-favorites", favorites),
            ("core-collection", collection),
            ("core-selection", selection),
            ("core-visit-order", visit_order),
            ("core-selection-memory", selection_memory),
            ("core-session", session),
            ("core-apply-flow", apply_flow),
            ("core-builtin-apply-flow", builtin_apply_flow),
            ("core-restore-flow", restore_flow),
            ("core-island-catalog", island_catalog),
            ("core-island-filter", island_filter),
            ("core-island-favorites", island_favorites),
            ("core-island-selection", island_selection),
            ("core-island-collection", island_collection),
            ("core-island-recovery", island_recovery),
            ("core-island-load", island_load),
            ("core-island-actions", island_actions),
            ("core-aura-mode", aura_mode),
            ("core-aura-policy", aura_policy),
            ("core-aura-drafts", aura_drafts),
            ("core-aura-colors", aura_colors),
            ("core-aura-profiles", aura_profiles),
            ("core-aura-status", aura_status),
            ("core-aura-reconciliation", aura_reconciliation),
            ("core-aura-entry", aura_entry),
            ("core-aura-operation-ui", aura_operation_ui),
            ("core-aura-feedback", aura_feedback),
            ("core-aura-completion", aura_completion),
            ("core-aura-preflight", aura_preflight),
            ("core-aura-rollback", aura_rollback),
            ("core-aura-unverified", aura_unverified),
            ("core-aura-report", aura_report),
            ("core-aura-plan", aura_plan),
            ("core-aura-preview", aura_preview),
            ("core-aura-capability", aura_capability),
            ("core-aura-target", aura_target),
            ("core-aura-diagnostic-text", aura_diagnostic_text),
            ("core-aura-diagnostic-log", aura_diagnostic_log),
            ("core-aura-color-presentation", aura_color_presentation),
            *((f"adapter-{index}", relative) for index, relative in enumerate(APP_ADAPTER_RELATIVE_PATHS)),
            *((f"service-{index}", relative) for index, relative in enumerate(APP_SERVICE_RELATIVE_PATHS)),
        ):
            fixture_repo = Path(temporary) / kind
            for relative in APP_VALIDATION_RELATIVE_PATHS:
                if relative == missing_relative:
                    continue
                source = fixture_repo / relative
                source.parent.mkdir(parents=True, exist_ok=True)
                source.touch()
            missing_source = fixture_repo / missing_relative
            missing_source.parent.mkdir(parents=True, exist_ok=True)
            expect_failure(f"missing {kind} source file", copy.deepcopy(project), fixture_repo, "file or parent is missing")
            count += 1
            missing_source.symlink_to(fixture_repo / APP_VALIDATION_RELATIVE_PATHS[0])
            expect_failure(f"symbolic link {kind} source", copy.deepcopy(project), fixture_repo, "symbolic link")
            count += 1
    with tempfile.TemporaryDirectory(prefix="eagle-core-membership-parent-") as temporary:
        for directory in ("EagleCore", "EagleAdapters", "EagleServices"):
            fixture_repo = Path(temporary) / directory
            for relative in APP_VALIDATION_RELATIVE_PATHS:
                if PurePosixPath(relative).parts[1] == directory:
                    continue
                source = fixture_repo / relative
                source.parent.mkdir(parents=True, exist_ok=True)
                source.touch()
            outside = fixture_repo / "source-fixture"
            outside.mkdir()
            (fixture_repo / APP_SOURCE_DIRECTORY / directory).symlink_to(outside, target_is_directory=True)
            expect_failure(f"symbolic link {directory} source parent", copy.deepcopy(project), fixture_repo, "symbolic link")
            count += 1
    return count


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    arguments = parser.parse_args()
    try:
        project = load_project(arguments.repo)
        membership = inspect_membership(project, arguments.repo)
        regression_count = _negative_regressions(project, arguments.repo)
    except (ValueError, AssertionError) as error:
        parser.exit(1, f"Eagle validation project membership failed: {error}\n")
    names = ", ".join(item["name"] for item in membership["configurations"]["target"])
    print(
        f"PASS: {membership['source_count']} approved sources "
        f"({membership['core_count']} Core, {membership['adapter_count']} adapters, "
        f"{membership['service_count']} app services) belong to "
        f"{membership['target_name']} ({membership['product_path']}) through synchronized "
        f"root {membership['synchronized_root']}; configurations: {names}."
    )
    print(f"PASS: {regression_count} invalid membership and filesystem cases were rejected.")


if __name__ == "__main__":
    main()
