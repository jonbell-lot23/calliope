import Foundation
#if os(macOS)
import Security
#endif

/// What this build is actually signed with.
///
/// Exists because of one trap (met first in Kiwi and Parlando): `PrivateCloudComputeLanguageModel` reports
/// itself available on an eligible device whether or not the app holds the
/// `com.apple.developer.private-cloud-compute` entitlement, and the first request then dies inside the
/// framework with a `fatalError` that cannot be caught. So Calliope checks its own signature first.
///
/// - **Mac**: the running process's own entitlements, from the system.
/// - **iPhone**: `embedded.mobileprovision`, which development, ad-hoc and TestFlight builds carry. An App
///   Store build has none, so it says for itself what has been granted: `CalliopeEntitlementsGranted` in
///   Info.plist, which must list exactly what Calliope.entitlements asks for.
/// - **Simulator**: never; it can't reach Private Cloud Compute.
enum Entitlements {
    static let privateCloudCompute = "com.apple.developer.private-cloud-compute"

    static func has(_ key: String) -> Bool {
        #if targetEnvironment(simulator)
        return false
        #elseif os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, key as CFString, nil) else { return false }
        return (value as? Bool) ?? true
        #else
        guard let entitlements = profileEntitlements else {
            let granted = Bundle.main.infoDictionary?["CalliopeEntitlementsGranted"] as? [String] ?? []
            return granted.contains(key)
        }
        if let flag = entitlements[key] as? Bool { return flag }
        return entitlements[key] != nil
        #endif
    }

    #if os(iOS) && !targetEnvironment(simulator)
    private static let profileEntitlements: [String: Any]? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        // The profile is a CMS envelope around a plist. The system has already verified the signature; this
        // just finds the plist inside it.
        guard let start = data.range(of: Data("<plist".utf8)),
              let end = data.range(of: Data("</plist>".utf8))
        else { return nil }
        guard let parsed = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return parsed["Entitlements"] as? [String: Any]
    }()
    #endif
}
