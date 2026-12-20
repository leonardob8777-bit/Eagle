# Tendies archive destination containment

Branch `audit/eagle-adjacent-archive-20261220` starts at integration
`607fb7e4`. No native access engine or PosterBoard mutation behavior changed.

The original `EagleTendiesPackage.extract` normalized archive components and
rejected `..`, but it created directories by pathname. The streaming
`ZipArchive.extract(entry,to:)` also published by pathname. A source-extracted
host fixture seeded a symlink before extraction and reproduced writes outside
the chosen root in two cases:

| Existing path | ZIP entry | Baseline result |
| --- | --- | --- |
| `destination -> outside` | `0.png` | `outside/0.png` created |
| `destination/links -> outside` | `links/0.png` | `outside/0.png` created |

The normal `withDescriptors` caller creates a UUID temporary root in the
app's own tmp directory. A ZIP alone cannot predict that path or create a
symlink from ZIP metadata in this extractor. The fixture characterizes an
already occupied root or a same-container race; it is not evidence that a
remote package alone escapes on an iPhone.

The candidate opens the fresh root and each child directory with `O_NOFOLLOW`
and carries directory descriptors through the extraction. `ZipArchive`
retains one streaming/CRC implementation: its existing URL method still
works, while an internal overload opens its temporary file with `openat` and
publishes with `renameat` inside the pinned parent. A symlink occupying the
final file name is replaced as an entry rather than followed. ZIP expansion
remains bounded by the existing 4096 entry and 1.2 GiB aggregate checks,
256 MiB per-entry streaming ceiling, and metadata caps.

`python3 scripts/lab_tendies_preexisting_symlink.py` compiles the actual
`extract` method body and directory helper. Root and nested symlinks fail
without creating outside bytes; a leaf symlink is atomically replaced inside
the root while its outside target remains unchanged. The historical RED was
observed before the production edit; the candidate run is GREEN for all
three positions. The separate ZIP streaming fixture retains its 128 MiB
deflate memory check and now exercises the descriptor path for a stored file
and a corrupt CRC. Entry-count, metadata, installer, explicit-route and
archive-boundary checks passed.

This is host evidence. It does not prove sandbox acceptance, actual wallpaper
installation, user-visible selection or Restore on an iPhone. A different
actor with access to the app's tmp directory could still rename the root
after extraction and before descriptor discovery; the higher-level receipt
and selective Restore contracts must remain separate.
