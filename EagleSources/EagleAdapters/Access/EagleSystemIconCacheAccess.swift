/// Preserves the existing asynchronous IconServices request and its reply logging.
nonisolated struct EagleSystemIconCacheAccess: EagleIconCacheAccess {
    func requestInvalidation() {
        EagleClearIconCache()
    }
}
