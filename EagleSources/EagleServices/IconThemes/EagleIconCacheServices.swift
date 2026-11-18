/// Cache requests remain available independently of the RemoteCall build option.
nonisolated enum EagleIconCacheServices {
    static let live: any EagleIconCacheAccess = EagleSystemIconCacheAccess()
}
