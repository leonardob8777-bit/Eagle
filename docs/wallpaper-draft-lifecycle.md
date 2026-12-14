# Wallpaper video drafts

PhotosPicker's temporary video is copied to Eagle's cache for the live preview and for wallpaper generation. The copy is limited to 512 MB before and after copying. Invalid selections release their copy immediately. Replacing a selection releases the previous copy; an installer task retains its copy until generation finishes.

The cache importer removes Eagle drafts from earlier app launches. It also removes old drafts with Eagle's former UUID-only names from `Documents/Wallpaper Drafts`. Each import scans at most 256 direct entries and removes at most 8 matching regular files in each directory. It preserves the selected source and current-session drafts, ignores symlinks and hardlinks, and rejects a symlink as the cache draft directory. Other files in those directories are left alone. A process killed during import can leave a partial cache file until a later import; the operating system may also purge cache files under storage pressure.

The bounded scan starts at the beginning of a directory each time. In a directory with more than 256 unrelated entries ahead of old drafts, some old drafts may remain indefinitely. This is a cleanup limit, not a promise that every orphan will eventually be removed. The legacy UUID-only pattern is unchanged; a UUID-named `.mov` in the former Documents draft folder may still match it, so do not expand that rule without stronger ownership evidence.

This changes draft storage and cleanup only. It does not establish that a generated wallpaper appears or plays correctly on a physical device. Validate that separately by installing, selecting and restoring a wallpaper on each target iOS version.
