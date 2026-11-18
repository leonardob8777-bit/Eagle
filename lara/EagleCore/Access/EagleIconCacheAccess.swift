/// Requests cache invalidation without claiming that the service completed it.
nonisolated protocol EagleIconCacheAccess: Sendable {
    func requestInvalidation()
}
