import Foundation

@main
private enum VerifyTerminusSandboxBoundary {
    static func failure(
        _ result: Result<Void, EagleTerminusSandboxFailure>
    ) -> EagleTerminusSandboxFailure? {
        if case .failure(let reason) = result { return reason }
        return nil
    }

    static func main() {
        let version = OperatingSystemVersion(
            majorVersion: 27, minorVersion: 2, patchVersion: 1
        )
        let exact = EagleAccessContext(
            version: version, machine: "iPhone12,8", systemBuild: "24B156"
        )
        let unknown = EagleAccessContext(
            version: version, machine: "iPhone17,1", systemBuild: "24B115"
        )
        let lifecycleOnly = EagleAccessContext(
            version: version, machine: "iPhone19,4", systemBuild: "24C65"
        )
        let ready = EagleTerminusSandboxPrerequisites(
            generation: UUID(), kernelBase: 0xfffffff00700c000,
            mappedIOVerified: true, selfProc: 1, selfTask: 2
        )
        let boundary = EagleTerminusSandboxBoundary()
        precondition(failure(boundary.open(context: exact, prerequisites: ready)) ==
                     .backendUnavailable)
        precondition(!boundary.isReady)
        precondition(failure(boundary.open(context: unknown, prerequisites: ready)) ==
                     .noExactProfile)
        precondition(failure(boundary.open(context: lifecycleOnly, prerequisites: ready)) ==
                     .profileHasNoMappedKRW)
        let noKernel = EagleTerminusSandboxPrerequisites(
            generation: ready.generation, kernelBase: ready.kernelBase,
            mappedIOVerified: false, selfProc: 1, selfTask: 2
        )
        precondition(failure(boundary.open(context: exact, prerequisites: noKernel)) ==
                     .kernelSessionUnverified)
        let noIdentity = EagleTerminusSandboxPrerequisites(
            generation: ready.generation, kernelBase: ready.kernelBase,
            mappedIOVerified: true, selfProc: 0, selfTask: 0
        )
        precondition(failure(boundary.open(context: exact, prerequisites: noIdentity)) ==
                     .selfIdentityUnavailable)
        boundary.invalidate()
        precondition(!boundary.isReady)
        print("PASS: Terminus sandbox stays unavailable without exact native backend")
    }
}
