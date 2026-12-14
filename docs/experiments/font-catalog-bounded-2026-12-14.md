# Remote font catalog transfer bound (isolated candidate)

Branch: `stability/font-catalog-bounded`, based on integration commit `45ef2a96`.

The remote font catalog path now calls the existing `EagleBoundedDownloadedData.fetch` with the same 2 MiB cap. Its per-task download delegate cancels a response whose announced or received length exceeds that cap. The transport still requires HTTP 2xx and nonempty content before the repository store decodes the catalog. The bundled catalog path, the 64 MiB font-file validation, the font binary download path and official SHA/policy checks are unchanged.

`URLRequest(url:)` retains the default protocol cache policy used by a URLSession request. This candidate does not change the repository's configured URL or its store/cache keys. A large non-2xx response can now fail with `dataLengthExceedsMaximum` before the transport checks its HTTP status; a small non-2xx response still fails with `badServerResponse`. This changes only which error describes an already rejected oversized response.

`scripts/verify_font_catalog_bounded_network.py` compiles the production transport and shared reader, then serves a real local HTTP fixture. It checks exact GET bytes, 404, empty 200, declared-size and chunked oversized responses, active and immediate cancellation, and confirms the server did not send the complete oversized response. The existing font transport, bounds, store, concurrency, bundled catalog, guide and feature-safety fixtures also cover the unchanged paths.

These are local macOS tests and an unsigned iOS build gate. They do not establish that remote repository hosts, physical iPhones, or a system font change work on a particular iOS release. No IPA is produced by this candidate.
