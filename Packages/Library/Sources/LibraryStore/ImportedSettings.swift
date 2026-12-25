/// How the person had Wispr Flow set up. Anything Wispr didn't say is nil or empty.
public struct ImportedSettings: Codable, Hashable, Sendable {
    public struct Shortcut: Codable, Hashable, Sendable {
        /// Mac key codes, all held together.
        public var keys: [Int]
        /// Wispr's own name for it: "ptt" is hold to talk, "popo" is hands-free.
        public var action: String
        public init(keys: [Int], action: String) { self.keys = keys; self.action = action }
    }
    public var shortcuts: [Shortcut] = []
    public var languages: [String] = []
    public var playsSounds: Bool?
    public var opensAtLogin: Bool?
    public var hidesBar: Bool?
    public var detectsMeetings: Bool?
    public var learnsWords: Bool?
    /// How formal to be, by kind of app: "work", "email", "personal" or "other".
    public var styles: [String: String] = [:]
    /// How much tidying up, such as "light".
    public var cleanup: String?
    /// Wispr's built-in polish rules, on or off.
    public var polishRules: [String: Bool] = [:]
    /// Polish instructions the person wrote.
    public var polishInstructions: [String] = []
    /// Names of microphones, the preferred one first.
    public var microphones: [String] = []
    /// How long transcripts are kept, such as "never_delete".
    public var keepsTranscripts: String?
    public init() {}
}
