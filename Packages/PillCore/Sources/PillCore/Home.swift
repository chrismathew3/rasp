import Foundation
import Security

/// Where Rasp keeps its things. It was first called Fluid Pill, and a Mac that has something under that name goes on using
/// it right where it is. Nothing is ever moved or copied. This is the only place that knows about the old name.
public enum Home {
    /// The library, the recordings and the speech model.
    public static let folder = pick(old: "Fluid Pill", new: "Rasp", in: .applicationSupportDirectory)
    /// Recordings on their way to becoming text. One that a crash cut off is still here the next time.
    public static let takes = pick(old: "FluidPill", new: "Rasp", in: .temporaryDirectory)
    /// The name API keys are kept under in the Keychain.
    public static let keychain = pick(old: "Fluid Pill API keys", new: "Rasp API keys")

    static func pick(old: String, new: String, in parent: URL) -> URL {
        let before = parent.appending(path: old, directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: before.path) ? before : parent.appending(path: new, directoryHint: .isDirectory)
    }

    static func pick(old: String, new: String) -> String { hasKeys(old) ? old : new }

    /// Only asks whether there's an item. It never reads one, so macOS has no reason to ask the person anything.
    private static func hasKeys(_ service: String) -> Bool {
        for guarded in [true, false] {
            let item = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrSynchronizable: false,
                        kSecUseDataProtectionKeychain: guarded, kSecMatchLimit: kSecMatchLimitOne] as [CFString: Any]
            switch SecItemCopyMatching(item as CFDictionary, nil) {
            case errSecItemNotFound, errSecMissingEntitlement: continue
            // Any other answer means there may be keys there, and losing sight of them is worse than an old name.
            default: return true
            }
        }
        return false
    }
}
