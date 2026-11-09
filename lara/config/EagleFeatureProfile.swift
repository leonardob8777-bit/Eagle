//
//  EagleFeatureProfile.swift
//  Eagle
//
//  Feature availability for Eagle's app surfaces.
//

import Foundation

enum EagleCapability: String, CaseIterable {
    case exploit
    case vfs
    case sandbox
    case remoteCall
}

enum EagleFeature: String, CaseIterable {
    // SpringBoard
    case remoteCallCustomizer
    case liquidGlass
    case springBoardCustomizer

    // Lock Screen
    case passcodeTheme

    // Apps
    case cardOverwrite
    case appDecrypt
    case threeAppBypass
    case unblacklist
    case jitEnabler

    // User Interface
    case dirtyZero
    case showHiddenIcons
    case mobileGestalt
    case fontOverwrite
    case systemColorPatcher

    // System
    case varClean
    case customOverwrite
    case otaUpdates
    case screenTime

    // Utilities
    case extraTools
    case fileManagerTab
    case respringAction
    case panicAction

    /// Each set is a valid capability path. A feature with more than one path
    /// can run when any one of those paths is ready.
    var supportedCapabilityPaths: [Set<EagleCapability>] {
        switch self {
        case .remoteCallCustomizer:
            return [[.exploit, .remoteCall]]
        case .liquidGlass, .springBoardCustomizer, .cardOverwrite,
             .dirtyZero, .fontOverwrite, .customOverwrite:
            return [[.exploit, .vfs]]
        case .passcodeTheme, .appDecrypt, .threeAppBypass, .unblacklist,
             .jitEnabler, .mobileGestalt, .varClean:
            return [[.exploit, .sandbox]]
        case .showHiddenIcons:
            return [[.exploit, .vfs], [.exploit, .sandbox]]
        case .systemColorPatcher:
            return [[.exploit, .vfs, .sandbox]]
        case .otaUpdates, .screenTime, .extraTools, .fileManagerTab,
             .respringAction, .panicAction:
            return [[.exploit]]
        }
    }
}

enum EagleFeatureProfile {
    /// Keep feature visibility separate from engine readiness.
    static let disabledFeatures: Set<EagleFeature> = []

    static func includes(_ feature: EagleFeature) -> Bool {
        !disabledFeatures.contains(feature)
    }
}
