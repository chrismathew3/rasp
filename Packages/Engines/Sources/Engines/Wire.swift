import Foundation
import PillCore

/// Looks up an API key when it's needed, so no writer holds on to one.
public typealias KeyLookup = @Sendable () throws -> String?

/// Which model does the quick work and which does the careful work.
public struct Models: Hashable, Sendable, Codable {
    public var cleanup: String
    /// Meeting notes and questions.
    public var notes: String
    public init(cleanup: String, notes: String) { self.cleanup = cleanup; self.notes = notes }

    func pick(for purpose: WritingRequest.Purpose) -> String { purpose == .cleanup ? cleanup : notes }
}

typealias Yield = (String) -> Void

/// Runs `work` in a task that stops as soon as nobody is reading.
func streaming(_ work: @escaping @Sendable (Yield) async throws -> Void) -> AsyncThrowingStream<String, any Error> {
    AsyncThrowingStream { continuation in
        let task = Task {
            do {
                try await work { continuation.yield($0) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}

typealias JSON = [String: Any]

extension JSON {
    subscript(path: String...) -> Any? {
        path.dropFirst().reduce(self[path[0]]) { ($0 as? JSON)?[$1] }
    }
}

/// Everything that goes wrong with an AI service, said the way a person would want to hear it.
/// The service's own message is never passed on: some of them repeat part of the key.
enum Trouble: Error, Equatable {
    case badKey, noCredit, tooMany, busy, noModel, tooLong, declined, outOfRoom, dropped, slow, offline, unreachable, refused(Int)

    /// `code` is the service's own short name for the error.
    init(status: Int, code: String, message: String = "") {
        let code = code.lowercased(), all = code + " " + message.lowercased()
        func named(_ words: String...) -> Bool { words.contains(where: code.contains) }
        func says(_ words: String...) -> Bool { words.contains(where: all.contains) }
        if status == 402 || says("credit", "billing") || named("spend_limit", "usage_limit", "insufficient_quota", "quota_exceeded", "payment_required") {
            self = .noCredit
        } else if status == 401 || status == 403 || named("authentication", "invalid_api_key") || says("api key not valid") {
            self = .badKey
        } else if status == 404 || named("not_found") {
            self = .noModel
        } else if status == 413 || named("too_large", "context_length") || says("too long", "context length") {
            self = .tooLong
        } else if status == 429 || named("rate_limit", "too_many_requests") {
            self = .tooMany
        } else if status >= 500 || named("overloaded", "server_error", "unavailable", "internal", "api_error") {
            self = .busy
        } else {
            self = .refused(status)
        }
    }

    init(_ error: URLError) {
        self = switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: .offline
        case .timedOut: .slow
        case .networkConnectionLost, .badServerResponse, .cannotParseResponse: .dropped
        default: .unreachable
        }
    }

    func plain(_ name: String, model: String, onThisMac: Bool) -> Plain {
        let message = switch self {
        case .badKey: "\(name) didn’t accept your API key. Check it in Settings."
        case .noCredit: "Your \(name) account is out of credit or over its limit. Sort that out with \(name), then try again."
        case .tooMany: "\(name) is getting too many requests from your account. Wait a minute, then try again."
        case .busy: "\(name) is having trouble right now. Try again in a moment."
        case .noModel: "\(name) doesn’t have the model “\(model)”. Pick another in Settings."
        case .tooLong: "That’s more than \(name) can read at once. Pick a model with a bigger memory in Settings."
        case .declined: "\(name) declined to write this one. Try another AI."
        case .outOfRoom: "\(name) ran out of room before it finished. Try again, or pick another model in Settings."
        case .dropped: "The connection to \(name) dropped before it finished. Try again."
        case .slow: "\(name) took too long to answer. Try again."
        case .offline: "You’re offline. Connect to the internet, then try again."
        case .unreachable: onThisMac ? "\(name) isn’t running. Open it, then try again." : "Can’t reach \(name). Check your internet connection, then try again."
        case .refused(let status): "\(name) couldn’t take that request (error \(status)). Try another model in Settings."
        }
        return Plain(message)
    }
}

/// Asks one AI over HTTP and passes its words on as they arrive.
struct Wire: Sendable {
    enum Piece { case words(String), nothing, done }

    var name: String
    var model: String
    var session: URLSession
    var onThisMac = false

    static let session: URLSession = {
        // Nothing is cached or kept on disk.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        return URLSession(configuration: configuration)
    }()

    static func post(_ url: URL, _ headers: [String: String], _ body: JSON) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// `read` turns one event into words. A stream that ends before `read` says it's done was cut off.
    func send(_ request: URLRequest, to yield: Yield, read: (JSON) throws -> Piece) async throws {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw try await Self.trouble(status, bytes) }
            // Split by hand: `bytes.lines` also breaks on characters that are allowed inside JSON.
            var line = Data()
            for try await byte in bytes {
                guard byte == UInt8(ascii: "\n") else { line.append(byte); continue }
                defer { line.removeAll(keepingCapacity: true) }
                guard line.starts(with: Data("data:".utf8)) else { continue }
                let payload = line.dropFirst(5)
                if String(decoding: payload, as: UTF8.self).trimmingCharacters(in: .whitespaces) == "[DONE]" { return }
                guard let event = try? JSONSerialization.jsonObject(with: payload) as? JSON else { continue }
                switch try read(event) {
                case .words(let words): yield(words)
                case .nothing: break
                case .done: return
                }
            }
            throw Trouble.dropped
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw plain(Trouble(error))
        } catch let trouble as Trouble {
            throw plain(trouble)
        }
    }

    func plain(_ trouble: Trouble) -> Plain { trouble.plain(name, model: model, onThisMac: onThisMac) }

    private static func trouble(_ status: Int, _ bytes: URLSession.AsyncBytes) async throws -> Trouble {
        var body = Data()
        for try await byte in bytes.prefix(20_000) { body.append(byte) }
        let said = try? JSONSerialization.jsonObject(with: body)
        return trouble(status, in: ((said as? [JSON])?.first ?? said as? JSON) ?? [:])
    }

    static func trouble(_ status: Int = 0, in event: JSON) -> Trouble {
        let error = event["error"] as? JSON ?? event
        let code = ["type", "code", "status"].compactMap { error[$0] as? String }.joined(separator: " ")
        return Trouble(status: status, code: code, message: error["message"] as? String ?? "")
    }
}

extension Wire {
    static func required(_ key: KeyLookup, for name: String) throws -> String {
        guard let key = try key(), !key.isEmpty else { throw Plain("Add your \(name) API key in Settings.") }
        return key
    }

    static func readiness(_ key: KeyLookup, for name: String) -> Readiness {
        do {
            _ = try required(key, for: name)
            return .ready
        } catch { return .needs(error.localizedDescription) }
    }
}
