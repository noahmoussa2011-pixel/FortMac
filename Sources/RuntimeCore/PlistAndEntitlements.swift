import Foundation

public enum PlistSanitizer {
    /// Adapts an iOS Info.plist for native landscape macOS Catalyst launch.
    /// Does not modify any game assets or bundle identifiers unnecessarily.
    public static func adaptInfoPlistForCatalyst(data: Data) throws -> Data {
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [.mutableContainersAndLeaves],
            format: &format
        ) as? [String: Any] else {
            throw NSError(
                domain: "FortMac.PlistSanitizer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Info.plist root is not a dictionary."]
            )
        }

        // Catalyst / macOS launch compatibility keys
        plist["LSRequiresIPhoneOS"] = false
        plist["UIRequiresFullScreen"] = true
        plist["UISupportsTrueScreenSizeOnMac"] = true
        plist["LSSupportsGameMode"] = true
        plist["LSMinimumSystemVersion"] = "14.0"
        plist["UIDeviceFamily"] = [1, 2, 6]
        plist["UISupportedInterfaceOrientations"] = [
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight"
        ]
        plist["UISupportedInterfaceOrientations~ipad"] = [
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight"
        ]

        // Disable pointer capture / desktop quirks that break Catalyst resizing
        plist["UIApplicationSupportsIndirectInputEvents"] = true

        // Clean up display name for desktop feel if empty
        if (plist["CFBundleDisplayName"] as? String)?.isEmpty ?? true {
            if let name = plist["CFBundleName"] as? String, !name.isEmpty {
                plist["CFBundleDisplayName"] = name
            }
        }

        return try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        )
    }

    /// Generates a minimal sanitized entitlements plist that allows ad-hoc signing
    /// and dylib loading **without disabling SIP** on macOS.
    public static func sanitizedAdHocEntitlements(allowAudioInput: Bool = true) throws -> Data {
        var entitlements: [String: Any] = [
            "com.apple.security.app-sandbox": false,
            "com.apple.security.cs.disable-library-validation": true,
            "com.apple.security.cs.allow-dyld-environment-variables": true,
            "com.apple.security.network.client": true,
            "com.apple.security.network.server": true,
            "com.apple.security.files.user-selected.read-write": true
        ]
        if allowAudioInput {
            entitlements["com.apple.security.device.audio-input"] = true
        }
        return try PropertyListSerialization.data(
            fromPropertyList: entitlements,
            format: .xml,
            options: 0
        )
    }
}
