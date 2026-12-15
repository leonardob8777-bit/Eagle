# Font repository downloads after removal

## Finding

Removing a repository invalidated its catalog response, but a font or emoji
download already waiting for `transport.download` could still validate and
publish its temporary file after that repository was removed. The controlled
actor/store fixture reproduced this before the guard: a removed repository
published its completed download.

## Change

The Store stamps decoded catalog data with the URL that fetched it; catalog
JSON cannot supply that field. Each download captures the URL's removal epoch.
After the awaited download, the Store checks that the repository is still
present and that its epoch has not changed before validation and publication.
A removal followed by re-adding the same URL also invalidates the old request.
The existing `defer` deletes a discarded temporary file. Existing cached
fonts and emoji remain untouched. A synchronous publication seam keeps the
original create, remove and move behavior while allowing a host fixture to
observe publication without writing to the user's cache.

## Verification and limits

`verify_font_repository_concurrency.py` failed on the old publication path,
then passed with a current download, a removed emoji repository, and a font
repository removed and re-added during its download. It checks temporary-file
cleanup and the existing duplicate-destination and catalog-order behavior.
The repository store, bundled catalog, transport, bounds and feature-safety
fixtures also pass. No device download, font apply, or iOS 26 effect is claimed.

This guard covers repository data fetched by the Store and explicit bulk
downloads, which are the app's catalog routes. A caller that constructs
`EagleFontRepoData` directly without a repository URL retains the old local
download behavior. Repository removal does not cancel the network transfer
already in progress; it prevents its publication after completion.
