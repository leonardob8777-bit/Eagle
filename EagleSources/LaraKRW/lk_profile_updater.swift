//
//  LKProfileUpdater.swift
//  lara
//
//  Profile-only signed offsets distribution:
//  - offsets come ONLY from https://lara-f2.pages.dev/v1/profile/<machine>/<build>.json
//  - Ed25519 signature verified with the embedded key (CryptoKit)
//  - cache in Library/Caches/offsets_profiles; startup uses valid cache or
//    synchronously fetches from the Worker; later launches refresh with ETag
//  - no bundled profiles, no hardcoded/fallback offsets; invalid/unsigned
//    profiles are rejected and never overwrite the cache
//

import Foundation
import CryptoKit

@_cdecl("lara_swift_ed25519_verify")
public func lara_swift_ed25519_verify(_ pub: UnsafePointer<UInt8>,
                                      _ msg: UnsafePointer<UInt8>,
                                      _ msgLen: Int,
                                      _ sig: UnsafePointer<UInt8>,
                                      _ sigLen: Int) -> Bool {
    guard sigLen == 64 else { return false }
    let keyData = Data(bytes: pub, count: 32)
    guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return false }
    let signature = Data(bytes: sig, count: sigLen)
    let message = Data(bytes: msg, count: msgLen)
    return key.isValidSignature(signature, for: message)
}

// Profile fetching and signature checks run on the native worker, never the
// UI actor. The only stored dependency is an immutable, thread-safe URLSession.
nonisolated final class LKProfileUpdater: Sendable {
    static let shared = LKProfileUpdater()

    static let primaryBase = "https://lara-f2.pages.dev/v1"

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 15
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        cfg.httpAdditionalHeaders = ["User-Agent": "lara/0.2"]
        session = URLSession(configuration: cfg)
    }

    // MARK: - C bridge helpers

    private func currentIdentity() -> (machine: String, build: String, uuid: String) {
        let m = String(cString: lara_profile_current_machine())
        let b = String(cString: lara_profile_current_build())
        let u = String(cString: lara_profile_current_kernel_uuid())
        return (m, b, u)
    }

    private func cachePaths(machine: String, build: String) -> (profile: URL, etag: URL, source: URL) {
        let p: String = machine.withCString { m in
            build.withCString { b in
                String(cString: lara_profile_cached_path(m, b))
            }
        }
        let prof = URL(fileURLWithPath: p)
        let dir = prof.deletingLastPathComponent()
        let etag = dir.appendingPathComponent("\(machine)-\(build).etag")
        let source = dir.appendingPathComponent("\(machine)-\(build).source")
        return (prof, etag, source)
    }

    private func verifySigned(_ data: Data, machine: String, build: String, apply: Bool = false) -> (Bool, String) {
        var err = [CChar](repeating: 0, count: 256)
        let ok: Bool = data.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: UInt8.self).baseAddress
            return err.withUnsafeMutableBufferPointer { eb in
                machine.withCString { m in
                    build.withCString { b in
                        lara_profile_verify_signed_bytes(ptr, raw.count, m, b, apply,
                                                         eb.baseAddress, eb.count)
                    }
                }
            }
        }
        let e = String(cString: err)
        return (ok, e)
    }

    private func verifyCached(machine: String, build: String) -> (Bool, String) {
        var err = [CChar](repeating: 0, count: 256)
        let ok: Bool = err.withUnsafeMutableBufferPointer { eb in
            machine.withCString { m in
                build.withCString { b in
                    lara_profile_load_cached_signed(m, b, false, eb.baseAddress, eb.count)
                }
            }
        }
        return (ok, String(cString: err))
    }

    private func encodedPathSegment(_ s: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private func profileURLs(machine: String, build: String, mode: String) -> [String] {
        let m = encodedPathSegment(machine)
        let b = encodedPathSegment(build)
        if mode == "offline" {
            return ["http://127.0.0.1:9/v1/profile/\(m)/\(b).json"]
        }
        return ["\(Self.primaryBase)/profile/\(m)/\(b).json"]
    }

    // MARK: - HTTP

    private struct FetchResult {
        let status: Int
        let data: Data?
        let etag: String?
        let error: String
    }

    private func fetchOnce(urlString: String, etag: String?, timeout: TimeInterval) -> FetchResult {
        guard let url = URL(string: urlString) else {
            return FetchResult(status: 0, data: nil, etag: nil, error: "bad-url")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if let e = etag, !e.isEmpty {
            req.setValue(e, forHTTPHeaderField: "If-None-Match")
        }
        let sem = DispatchSemaphore(value: 0)
        var result = FetchResult(status: 0, data: nil, etag: nil, error: "no-response")
        let task = session.dataTask(with: req) { data, response, error in
            defer { sem.signal() }
            if let error = error {
                result = FetchResult(status: 0, data: nil, etag: nil, error: error.localizedDescription)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                result = FetchResult(status: 0, data: nil, etag: nil, error: "not-http")
                return
            }
            let et = http.value(forHTTPHeaderField: "ETag")
            result = FetchResult(status: http.statusCode, data: data, etag: et, error: "")
        }
        task.resume()
        if sem.wait(timeout: .now() + timeout + 2) == .timedOut {
            task.cancel()
            return FetchResult(status: 0, data: nil, etag: nil, error: "timeout")
        }
        return result
    }

    private func fetchWithBackoff(urlString: String, etag: String?, timeout: TimeInterval) -> FetchResult {
        var last = fetchOnce(urlString: urlString, etag: etag, timeout: timeout)
        if last.status != 0 { return last }
        // one retry with short backoff on transport errors/timeouts
        Thread.sleep(forTimeInterval: 1.0)
        last = fetchOnce(urlString: urlString, etag: etag, timeout: timeout)
        if last.status != 0 { return last }
        Thread.sleep(forTimeInterval: 2.0)
        return fetchOnce(urlString: urlString, etag: etag, timeout: timeout)
    }

    // MARK: - Index

    private func fetchIndex(mode: String) -> String {
        if mode == "offline" || mode == "startup" { return "index-skipped" }
        let u = "\(Self.primaryBase)/index.json"
        let r = fetchOnce(urlString: u, etag: nil, timeout: 5)
        if r.status == 200, let d = r.data,
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let builds = obj["builds"] as? [Any] {
            print("[remote] index url=\(u) status=200 builds=\(builds.count)")
            fflush(stdout)
            return "index-ok:\(builds.count)"
        }
        print("[remote] index unavailable (optional)")
        fflush(stdout)
        return "index-unavailable"
    }

    // MARK: - Main update

    @discardableResult
    private func runUpdate(mode: String) -> (ok: Bool, status: String) {
        let (machine, build, uuid) = currentIdentity()
        let lower = "\(machine.lowercased())-\(build.lowercased())"
        print("[remote] start mode=\(mode) machine=\(machine) build=\(build) kernel_uuid=\(uuid) key=\(String(cString: lara_profile_pubkey_fpr()))")
        fflush(stdout)

        if mode != "startup" { _ = fetchIndex(mode: mode) }

        let paths = cachePaths(machine: machine, build: build)
        var cachedEtag = ""
        // Only send If-None-Match when the matching cached profile file exists.
        // An older build's ETag file can outlive/rename the profile path; a 304
        // without a local body must never be treated as a cache hit.
        if FileManager.default.fileExists(atPath: paths.profile.path),
           let s = try? String(contentsOf: paths.etag, encoding: .utf8) {
            cachedEtag = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let urls = profileURLs(machine: machine, build: build, mode: mode)
        var lastErr = "no-url"
        for (_, url) in urls.enumerated() {
            let etag = cachedEtag
            var r = (mode == "startup")
                ? fetchOnce(urlString: url, etag: etag, timeout: 6)
                : fetchWithBackoff(urlString: url, etag: etag, timeout: 8)
            if r.status == 304 {
                let (cok, cerr) = verifyCached(machine: machine, build: build)
                print("[remote] ETAG HIT url=\(url) etag=\(cachedEtag) cache_verify=\(cok ? 1 : 0) err=\(cerr)")
                fflush(stdout)
                if cok {
                    return (true, "etag-hit")
                }
                // Stale ETag (profile path/version changed or body missing):
                // drop the ETag and unconditionally refetch the full profile.
                print("[remote] ETAG STALE cache_verify=0 err=\(cerr); refetching unconditionally")
                fflush(stdout)
                try? FileManager.default.removeItem(at: paths.etag)
                cachedEtag = ""
                r = (mode == "startup")
                    ? fetchOnce(urlString: url, etag: nil, timeout: 6)
                    : fetchWithBackoff(urlString: url, etag: nil, timeout: 8)
            }
            if r.status != 200 {
                let detail = r.error.isEmpty ? "http-\(r.status)" : r.error
                print("[remote] fetch fail url=\(url) status=\(r.status) err=\(detail)")
                fflush(stdout)
                lastErr = detail
                continue
            }
            guard let body = r.data, !body.isEmpty else {
                print("[remote] fetch fail url=\(url) empty-body")
                fflush(stdout)
                lastErr = "empty-body"
                continue
            }
            let (ok, err) = verifySigned(body, machine: machine, build: build, apply: false)
            if !ok {
                print("[remote] REJECT url=\(url) bytes=\(body.count) reason=\(err)")
                fflush(stdout)
                lastErr = "reject:\(err)"
                continue
            }
            // Atomic cache write + ETag/source metadata.
            do {
                try FileManager.default.createDirectory(at: paths.profile.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try body.write(to: paths.profile, options: .atomic)
                try (r.etag ?? "").write(to: paths.etag, atomically: true, encoding: .utf8)
                try url.write(to: paths.source, atomically: true, encoding: .utf8)
            } catch {
                print("[remote] cache write failed: \(error.localizedDescription)")
                fflush(stdout)
                lastErr = "cache-write-failed"
                continue
            }
            let (cok, cerr) = verifyCached(machine: machine, build: build)
            print("[remote] ACCEPT url=\(url) bytes=\(body.count) etag=\((r.etag ?? "").isEmpty ? "none" : "present") cache_verify=\(cok ? 1 : 0) err=\(cerr) apply=next-restart")
            fflush(stdout)
            if cok {
                return (true, "accepted")
            }
            lastErr = "cache-verify-failed:\(cerr)"
        }
        print("[remote] NO PROFILE available (Worker unreachable/invalid) reason=\(lastErr)")
        fflush(stdout)
        return (false, "no-profile:\(lastErr)")
    }

    func ensureProfileForStartup() -> Bool {
        clearCacheIfRequested()
        let (machine, build, _) = currentIdentity()
        let (cok, cerr) = verifyCached(machine: machine, build: build)
        if cok {
            print("[remote] startup cache valid machine=\(machine) build=\(build)")
            fflush(stdout)
            return true
        }
        print("[remote] startup no valid cache machine=\(machine) build=\(build) err=\(cerr); fetching Worker")
        fflush(stdout)
        let offline = CommandLine.arguments.contains("-profilenetoffline")
        let r = runUpdate(mode: offline ? "offline" : "startup")
        print("[remote] startup fetch result=\(r.ok ? 1 : 0) status=\(r.status)")
        fflush(stdout)
        return r.ok
    }

    func startAsync() {
        DispatchQueue.global(qos: .utility).async {
            _ = self.runUpdate(mode: "normal")
        }
    }

    private func clearCacheIfRequested() {
        guard CommandLine.arguments.contains("-profileclear") else { return }
        let (machine, build, _) = currentIdentity()
        let paths = cachePaths(machine: machine, build: build)
        let fm = FileManager.default
        try? fm.removeItem(at: paths.profile)
        try? fm.removeItem(at: paths.etag)
        try? fm.removeItem(at: paths.source)
        print("[remote] cache cleared machine=\(machine) build=\(build)")
        fflush(stdout)
    }

    func runProbe(offline: Bool, bad: Bool, raw: Bool = false) -> Bool {
        clearCacheIfRequested()
        let mode = offline ? "offline" : "normal"
        let r = runUpdate(mode: mode)
        print("[profilenet] mode=\(mode) result=\(r.ok ? 1 : 0) status=\(r.status)")
        fflush(stdout)
        return r.ok
    }

    // MARK: - Local signature/validation selftest

    private func loadCached(machine: String, build: String) -> Data? {
        let p: String = machine.withCString { m in
            build.withCString { b in String(cString: lara_profile_cached_path(m, b)) }
        }
        return try? Data(contentsOf: URL(fileURLWithPath: p))
    }

    func runSelfTest() -> Bool {
        let machine = String(cString: lara_profile_current_machine())
        let build = String(cString: lara_profile_current_build())
        var pass = true
        func report(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("[profiletest] \(name)=\(ok ? 1 : 0) \(detail)")
            fflush(stdout)
            if !ok { pass = false }
        }
        guard let valid = loadCached(machine: machine, build: build) else {
            report("cache_loaded", false, "no cached signed profile for \(machine)/\(build)")
            return false
        }
        report("cache_loaded", true, "bytes=\(valid.count)")
        let (vok, verr) = verifySigned(valid, machine: machine, build: build)
        report("valid_accept", vok, "err=\(verr)")

        if var obj = (try? JSONSerialization.jsonObject(with: valid)) as? [String: Any],
           var sig = obj["signature_ed25519"] as? String {
            if let first = sig.first {
                sig.removeFirst()
                sig.append(first == "0" ? "1" : "0")
            }
            obj["signature_ed25519"] = sig
            if let bad = try? JSONSerialization.data(withJSONObject: obj) {
                let (ok, err) = verifySigned(bad, machine: machine, build: build)
                report("tampered_signature_reject", !ok, "err=\(err)")
            } else { report("tampered_signature_reject", false, "encode-failed") }
        } else { report("tampered_signature_reject", false, "parse-failed") }

        if var obj = (try? JSONSerialization.jsonObject(with: valid)) as? [String: Any] {
            obj["machine"] = "iPhone99,1"
            if let bad = try? JSONSerialization.data(withJSONObject: obj) {
                let (ok, err) = verifySigned(bad, machine: machine, build: build)
                report("tampered_machine_reject", !ok, "err=\(err)")
            } else { report("tampered_machine_reject", false, "encode-failed") }
        }

        if var obj = (try? JSONSerialization.jsonObject(with: valid)) as? [String: Any] {
            obj["build"] = "FAKE999"
            if let bad = try? JSONSerialization.data(withJSONObject: obj) {
                let (ok, err) = verifySigned(bad, machine: machine, build: build)
                report("tampered_build_reject", !ok, "err=\(err)")
            } else { report("tampered_build_reject", false, "encode-failed") }
        }

        if var obj = (try? JSONSerialization.jsonObject(with: valid)) as? [String: Any],
           var prof = obj["profile"] as? [String: Any],
           var lo = prof["lara_offsets"] as? [String: Any] {
            if let v = lo["off_proc_p_pid"] as? NSNumber {
                lo["off_proc_p_pid"] = NSNumber(value: v.uint64Value + 1)
                prof["lara_offsets"] = lo
                obj["profile"] = prof
                if let bad = try? JSONSerialization.data(withJSONObject: obj) {
                    let (ok, err) = verifySigned(bad, machine: machine, build: build)
                    report("tampered_payload_reject", !ok, "err=\(err)")
                } else { report("tampered_payload_reject", false, "encode-failed") }
            } else { report("tampered_payload_reject", false, "payload-shape") }
        }

        if var obj = (try? JSONSerialization.jsonObject(with: valid)) as? [String: Any] {
            obj["kernel_uuid"] = "00000000-0000-0000-0000-000000000000"
            if let bad = try? JSONSerialization.data(withJSONObject: obj) {
                let (ok, err) = verifySigned(bad, machine: machine, build: build)
                report("kernel_uuid_mismatch_reject", !ok, "err=\(err)")
            } else { report("kernel_uuid_mismatch_reject", false, "encode-failed") }
        }

        let supFake = "iPhone17,5".withCString { m in "FAKE999".withCString { b in lara_profile_supported(m, b) } }
        report("unknown_build_fail_closed", !supFake)

        // Remote validation of iPhone18,2 / 24A446 (wide-VA profile) without applying it locally.
        let url446 = "\(Self.primaryBase)/profile/iPhone18,2/24A446.json"
        let r446 = fetchOnce(urlString: url446, etag: nil, timeout: 8)
        if r446.status == 200, let d446 = r446.data {
            let (ok446, err446) = verifySigned(d446, machine: "iPhone18,2", build: "24A446")
            var wide = false
            if let obj = (try? JSONSerialization.jsonObject(with: d446)) as? [String: Any],
               let prof = obj["profile"] as? [String: Any],
               let ex = prof["extra_db_offsets"] as? [String: Any],
               let sb = ex["static_kernel_base"] as? NSNumber,
               let te = ex["text_exec_base"] as? NSNumber {
                let sbv = sb.uint64Value, tev = te.uint64Value
                wide = sbv >= 0xfffffe0000000000 && sbv < 0xfffffe8000000000 &&
                       tev > sbv && tev < sbv + 0x10000000
            }
            report("iphone18_2_24A446_remote", ok446 && wide, "err=\(err446) wide_va=\(wide ? 1 : 0)")
        } else {
            report("iphone18_2_24A446_remote", false, "http=\(r446.status) err=\(r446.error)")
        }

        let (cok, cerr) = verifyCached(machine: machine, build: build)
        print("[profiletest] cached_verify=\(cok ? 1 : 0) err=\(cerr)")
        fflush(stdout)
        print("[profiletest] result=\(pass ? 0 : 1)")
        fflush(stdout)
        return pass
    }
}
