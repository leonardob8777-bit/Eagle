nonisolated enum CompleteStylePreviewStatus {
    case requiresAccess
    case ready
    case willSkip

    init(
        component: CompleteStyleComponent,
        accessReady: Bool,
        passcodeAvailable: Bool,
        cardAvailable: Bool
    ) {
        guard accessReady else {
            self = .requiresAccess
            return
        }

        switch component {
        case .wallpaper: self = .ready
        case .passcode: self = passcodeAvailable ? .ready : .willSkip
        case .card: self = cardAvailable ? .ready : .willSkip
        }
    }
}
