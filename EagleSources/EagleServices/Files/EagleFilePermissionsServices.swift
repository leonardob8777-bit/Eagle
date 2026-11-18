import Foundation

/// App composition for the existing APFS permission operations.
@MainActor
enum EagleFilePermissionsServices {
    static let live: any EagleFilePermissionsAccess = EagleDarkSwordFilePermissions()
}
