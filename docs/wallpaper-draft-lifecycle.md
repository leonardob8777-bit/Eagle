# Wallpaper video drafts

PhotosPicker's temporary video is copied to Eagle's cache for the live preview and for wallpaper generation. The copy is limited to 512 MB before and after copying. Invalid selections release their copy immediately. Replacing a selection releases the previous copy; an installer task retains its copy until generation finishes.

The cache importer removes Eagle drafts from earlier app launches. It also removes old drafts with Eagle's former UUID-only names from `Documents/Wallpaper Drafts`. Other files in those directories are left alone. A process killed during import can leave a partial cache file until the next import; the operating system may also purge cache files under storage pressure.

This changes draft storage and cleanup only. It does not establish that a generated wallpaper appears or plays correctly on a physical device. Validate that separately by installing, selecting and restoring a wallpaper on each target iOS version.
