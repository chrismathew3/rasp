import AVFoundation
import PillCore
import Speech

/// The speech models built into macOS.
///
/// Apple has two. One writes better sentences but ignores hints. The other listens for hints but forgets full stops. When
/// there are hints, both hear the recording at once and the names from the second go into the sentences of the first.
public struct AppleSpeech: Transcriber {
    /// Apple asks for no more than 100 phrases.
    static let mostHints = 100

    public let info = EngineInfo(id: "apple", name: "Apple", detail: "Listens with the speech model built into macOS. Nothing leaves this Mac.", isLocal: true)
    private let locale: Locale

    public init(locale: Locale = Locale(identifier: "en-US")) { self.locale = locale }

    private var language: String { Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier }

    private static func writer(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    private static func listener(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    /// Asks which models are on this Mac. `AssetInventory.status` isn't used, because it says "not installed" for models
    /// that another app or macOS itself installed, though they work.
    private static func has(_ locale: Locale?, in installed: [Locale]) -> Bool {
        installed.contains { $0.identifier(.bcp47) == locale?.identifier(.bcp47) }
    }

    public func readiness() async -> Readiness {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            return .unavailable("Apple’s speech model doesn’t know \(language) on this Mac.")
        }
        return Self.has(locale, in: await SpeechTranscriber.installedLocales) ? .ready : .needs("Download Apple’s speech model for \(language)")
    }

    /// Fetches what's missing from Apple. Only call this when the person presses a button that says so.
    public func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        var modules: [any SpeechModule] = []
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) { modules.append(Self.writer(locale)) }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: locale) { modules.append(Self.listener(locale)) }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: modules) else { return progress(1) }
        let watching = request.progress.observe(\.fractionCompleted) { done, _ in progress(done.fractionCompleted) }
        defer { watching.invalidate() }
        try await request.downloadAndInstall()
    }

    public func transcribe(_ recording: URL, hints: [String]) async throws -> String {
        switch await readiness() {
        case .ready: break
        case .needs(let step): throw Plain("\(step) in Settings first.")
        case .unavailable(let reason): throw Plain(reason + " Pick another speech engine.")
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return "" }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: recording) } catch { throw Plain("The recording couldn’t be read.") }

        let hints = Array(hints.prefix(Self.mostHints)), writer = Self.writer(locale)
        var listener: DictationTranscriber?
        if !hints.isEmpty, let same = await DictationTranscriber.supportedLocale(equivalentTo: locale), Self.has(same, in: await DictationTranscriber.installedLocales) {
            listener = Self.listener(same)
        }
        // Loading the models is most of the wait, so macOS keeps them ready for a while after each use.
        let analyzer = SpeechAnalyzer(modules: [writer] + (listener.map { [$0] } ?? []), options: .init(priority: .userInitiated, modelRetention: .lingering))
        let context = AnalysisContext()
        context.contextualStrings[.general] = hints
        try await analyzer.setContext(context)
        let format = file.processingFormat
        try await Turns.speech.take { try await analyzer.prepareToAnalyze(in: format) }

        let sentences = writer.results, names = listener?.results
        return try await withTaskCancellationHandler {
            async let written = sentences.reduce(into: [Word]()) { $0 += Word.all(in: $1.text) }
            async let named = names?.reduce(into: [Word]()) { $0 += Word.all(in: $1.text) } ?? []
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let text = try await Self.merge(named, into: written, hints: hints)
            try Task.checkCancellation()
            return text
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    struct Word: Equatable {
        var text: String, start: Double, end: Double

        static func all(in text: AttributedString) -> [Word] {
            text.runs.map { Word(text: String(text[$0.range].characters), start: $0.audioTimeRange?.start.seconds ?? -1, end: $0.audioTimeRange?.end.seconds ?? -1) }
        }
    }

    /// A hinted name comes back as one piece. It replaces the words spoken at the same moment, if they sound like it.
    static func merge(_ named: [Word], into written: [Word], hints: [String]) -> String {
        let wanted = Dictionary(hints.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var words = written
        for name in named {
            guard let hint = wanted[name.text.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)).lowercased()] else { continue }
            let spots = words.indices.filter { (name.start ..< max(name.start, name.end)).contains((words[$0].start + words[$0].end) / 2) }
            guard let first = spots.first, let last = spots.last else { continue }
            let old = words[first ... last].map(\.text).joined()
            guard !Sounds(old).matches(in: hint).isEmpty else { continue }
            let lead = old.prefix(while: \.isWhitespace), tail = String(old.reversed().prefix { $0.isPunctuation }.reversed())
            words.replaceSubrange(first ... last, with: [Word(text: lead + hint + tail, start: words[first].start, end: words[last].end)])
        }
        return words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
