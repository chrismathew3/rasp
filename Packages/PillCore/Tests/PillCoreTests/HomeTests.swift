import Foundation
import Security
import Testing
@testable import PillCore

/// All of it in temporary folders and under made-up Keychain names.
@Suite struct HomeTests {
    private func parent(with folders: String...) throws -> URL {
        let parent = URL.temporaryDirectory.appending(path: "home-\(UUID())", directoryHint: .isDirectory)
        for folder in [""] + folders { try FileManager.default.createDirectory(at: parent.appending(path: folder), withIntermediateDirectories: true) }
        return parent
    }

    @Test func `a new Mac gets the new folder, and only when something is put in it`() throws {
        let parent = try parent()
        defer { try? FileManager.default.removeItem(at: parent) }
        #expect(Home.pick(old: "Old", new: "New", in: parent).lastPathComponent == "New")
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty)
    }

    @Test func `a Mac with the old folder stays in it, and nothing moves`() throws {
        let parent = try parent(with: "Old/Models")
        defer { try? FileManager.default.removeItem(at: parent) }
        let file = parent.appending(path: "Old/library.sqlite")
        try Data("everything".utf8).write(to: file)
        #expect(Home.pick(old: "Old", new: "New", in: parent).lastPathComponent == "Old")
        #expect(try FileManager.default.subpathsOfDirectory(atPath: parent.path).sorted() == ["Old", "Old/Models", "Old/library.sqlite"])
        #expect(try Data(contentsOf: file) == Data("everything".utf8))
    }

    @Test func `the old folder wins even when both are there`() throws {
        let parent = try parent(with: "Old", "New")
        defer { try? FileManager.default.removeItem(at: parent) }
        #expect(Home.pick(old: "Old", new: "New", in: parent).lastPathComponent == "Old")
    }

    @Test func `keys stay under the old name for as long as there's one there`() throws {
        let old = "home-test-old-\(UUID())", new = "home-test-new-\(UUID())"
        let item = [kSecClass: kSecClassGenericPassword, kSecAttrService: old, kSecAttrAccount: "claude", kSecAttrSynchronizable: false] as [CFString: Any]
        defer { SecItemDelete(item as CFDictionary) }
        #expect(Home.pick(old: old, new: new) == new)
        #expect(SecItemAdd(item.merging([kSecValueData: Data("made-up".utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess)
        #expect(Home.pick(old: old, new: new) == old)
        // Looking changed nothing.
        var found: CFTypeRef?
        #expect(SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess && found as? Data == Data("made-up".utf8))
        #expect(SecItemDelete(item as CFDictionary) == errSecSuccess)
        #expect(Home.pick(old: old, new: new) == new)
    }
}
