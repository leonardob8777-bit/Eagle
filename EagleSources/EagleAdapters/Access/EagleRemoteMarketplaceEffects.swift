#if !DISABLE_REMOTECALL
/// Marketplace daemon operations used by Eagle's RemoteCall tools.
/// Session creation, teardown and serialization remain separate concerns.
nonisolated struct EagleRemoteMarketplaceEffects {
    func overwriteEligibility(session: RemoteCall) -> Int32 {
        euenabler_overwrite_eligibility(session)
    }

    func overrideCountryCode(
        session: RemoteCall,
        progress: @escaping (Double) -> Void
    ) {
        euenabler_override_country_code(session) { value in
            guard value.isFinite else { return }
            progress(min(1, max(0, value)))
        }
    }
}
#endif
