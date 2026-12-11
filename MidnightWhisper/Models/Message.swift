import Foundation
import SwiftUI

/// Represents an independent chat window belonging to a specific Persona.
struct ChatSession: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var personaId: String
    var title: String
    var isPinned: Bool
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case personaId = "persona_id"
        case title
        case isPinned = "is_pinned"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(
        id: String = UUID().uuidString,
        personaId: String,
        title: String = "新对话",
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.personaId = personaId
        self.title = title
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        personaId = try container.decodeIfPresent(String.self, forKey: .personaId) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "新对话"
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        createdAt = FlexibleDateParser.decodeIfPresent(from: container, forKey: .createdAt) ?? Date()
        updatedAt = FlexibleDateParser.decodeIfPresent(from: container, forKey: .updatedAt) ?? createdAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(personaId, forKey: .personaId)
        try container.encode(title, forKey: .title)
        try container.encode(isPinned, forKey: .isPinned)
        try container.encode(createdAt.ISO8601Format(), forKey: .createdAt)
        try container.encode(updatedAt.ISO8601Format(), forKey: .updatedAt)
    }
}

/// Reference to a locally archived MP3 clip for a message.
struct AudioFileItem: Identifiable, Codable, Hashable, Sendable {
    var id: String { "\(seq)-\(filename)-\(url ?? "")" }
    let filename: String
    let url: String?
    let seq: Int
    let duration: Double?

    enum CodingKeys: String, CodingKey {
        case filename
        case file
        case name
        case url
        case audioUrl = "audio_url"
        case seq
        case duration
    }

    init(filename: String, url: String? = nil, seq: Int = 0, duration: Double? = nil) {
        self.filename = filename
        self.url = url
        self.seq = seq
        self.duration = duration
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let rawString = try? single.decode(String.self) {
            if rawString.contains("/") {
                self.url = rawString
                self.filename = URL(string: rawString)?.lastPathComponent ?? rawString
            } else {
                self.url = nil
                self.filename = rawString
            }
            self.seq = 0
            self.duration = nil
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedURL = try container.decodeIfPresent(String.self, forKey: .url)
            ?? container.decodeIfPresent(String.self, forKey: .audioUrl)
        let decodedName = try container.decodeIfPresent(String.self, forKey: .filename)
            ?? container.decodeIfPresent(String.self, forKey: .file)
            ?? container.decodeIfPresent(String.self, forKey: .name)
        self.url = decodedURL
        if let decodedName, !decodedName.isEmpty {
            self.filename = decodedName
        } else if let decodedURL, let last = URL(string: decodedURL)?.lastPathComponent {
            self.filename = last
        } else {
            self.filename = ""
        }
        self.seq = try container.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        self.duration = try container.decodeIfPresent(Double.self, forKey: .duration)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(filename, forKey: .filename)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encode(seq, forKey: .seq)
        try container.encodeIfPresent(duration, forKey: .duration)
    }
}

enum MessageRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

/// A chat message preserving reasoning traces, raw TTS-tagged text (`contentRaw`),
/// clean display text (`contentDisplay`), and local archived MP3 files.
struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var turnId: String
    var role: MessageRole
    var reasoningContent: String?
    var contentRaw: String
    var contentDisplay: String
    var audioFiles: [AudioFileItem]
    var createdAt: Date
    var isStreaming: Bool
    var isInterrupted: Bool
    var audioDuration: TimeInterval?
    var ttsModelLabel: String

    enum CodingKeys: String, CodingKey {
        case id
        case turnId = "turn_id"
        case role
        case reasoningContent = "reasoning_content"
        case contentRaw = "content_raw"
        case contentDisplay = "content_display"
        case content
        case text
        case audioFiles = "audio_files"
        case createdAt = "created_at"
        case ttsModelLabel = "tts_model"
        case audioDuration = "audio_duration"
        case isInterrupted = "aborted"
    }

    init(
        id: String = UUID().uuidString,
        turnId: String = UUID().uuidString,
        role: MessageRole,
        reasoningContent: String? = nil,
        contentRaw: String,
        contentDisplay: String? = nil,
        audioFiles: [AudioFileItem] = [],
        createdAt: Date = Date(),
        isStreaming: Bool = false,
        isInterrupted: Bool = false,
        audioDuration: TimeInterval? = nil,
        ttsModelLabel: String = "s3-pro-free"
    ) {
        self.id = id
        self.turnId = turnId
        self.role = role
        self.reasoningContent = reasoningContent
        self.contentRaw = contentRaw
        self.contentDisplay = contentDisplay ?? TTSTagParser.stripTags(contentRaw)
        self.audioFiles = audioFiles
        self.createdAt = createdAt
        self.isStreaming = isStreaming
        self.isInterrupted = isInterrupted
        self.audioDuration = audioDuration
        self.ttsModelLabel = ttsModelLabel
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = try? container.decodeIfPresent(String.self, forKey: .id)
        let decodedIntId = try? container.decodeIfPresent(Int.self, forKey: .id)
        id = decodedId ?? decodedIntId.map(String.init) ?? UUID().uuidString

        turnId = try container.decodeIfPresent(String.self, forKey: .turnId) ?? id
        let roleRaw = try container.decodeIfPresent(String.self, forKey: .role) ?? "assistant"
        role = MessageRole(rawValue: roleRaw.lowercased()) ?? .assistant
        reasoningContent = try container.decodeIfPresent(String.self, forKey: .reasoningContent)

        let raw = try container.decodeIfPresent(String.self, forKey: .contentRaw)
            ?? container.decodeIfPresent(String.self, forKey: .content)
            ?? container.decodeIfPresent(String.self, forKey: .text)
            ?? ""
        contentRaw = raw

        if let display = try container.decodeIfPresent(String.self, forKey: .contentDisplay),
           !display.isEmpty {
            contentDisplay = display
        } else {
            contentDisplay = TTSTagParser.stripTags(raw)
        }

        let files = (try? container.decodeIfPresent([AudioFileItem].self, forKey: .audioFiles)) ?? []
        audioFiles = files.sorted { $0.seq < $1.seq }
        createdAt = FlexibleDateParser.decodeIfPresent(from: container, forKey: .createdAt) ?? Date()
        isStreaming = false
        isInterrupted = try container.decodeIfPresent(Bool.self, forKey: .isInterrupted) ?? false
        let sumDuration = files.compactMap(\.duration).reduce(0, +)
        let explicitDuration = try container.decodeIfPresent(Double.self, forKey: .audioDuration)
        audioDuration = explicitDuration ?? (sumDuration > 0 ? sumDuration : nil)
        ttsModelLabel = try container.decodeIfPresent(String.self, forKey: .ttsModelLabel) ?? "s3-pro-free"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(turnId, forKey: .turnId)
        try container.encode(role.rawValue, forKey: .role)
        try container.encodeIfPresent(reasoningContent, forKey: .reasoningContent)
        try container.encode(contentRaw, forKey: .contentRaw)
        try container.encode(contentDisplay, forKey: .contentDisplay)
        try container.encode(audioFiles, forKey: .audioFiles)
        try container.encode(createdAt.ISO8601Format(), forKey: .createdAt)
        try container.encode(ttsModelLabel, forKey: .ttsModelLabel)
        try container.encodeIfPresent(audioDuration, forKey: .audioDuration)
        try container.encode(isInterrupted, forKey: .isInterrupted)
    }

    var hasAudio: Bool {
        !audioFiles.isEmpty || (audioDuration ?? 0) > 0
    }

    var formattedDuration: String {
        let totalSeconds = Int((audioDuration ?? 0).rounded())
        let clamped = max(1, totalSeconds)
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

/// Connectivity status for direct Mac mini Splash endpoint.
struct HealthStatus: Sendable {
    let isHealthy: Bool
    let status: String
    let splashStatus: String
    let modelName: String
    let tokensPerSecond: Double?
    let rttMs: Int

    var summaryLabel: String {
        if let tps = tokensPerSecond, tps > 0 {
            return "Mac Splash · \(rttMs)ms · \(Int(tps.rounded())) tok/s"
        }
        return "Mac Splash · \(rttMs)ms"
    }
}

/// Parses Fish Audio S3-Pro emotion/delivery tags such as `[温柔轻声]` or `<whisper>...</whisper>`.
enum TTSTagParser {
    enum Segment: Equatable, Sendable {
        case text(String)
        case tag(String)
    }

    private static let tagRegex = try! NSRegularExpression(
        pattern: #"(\[[^\]\r\n]{1,32}\]|</?[A-Za-z][A-Za-z0-9_-]{0,24}>)"#,
        options: []
    )

    static func parseSegments(_ input: String) -> [Segment] {
        guard !input.isEmpty else { return [] }
        let nsInput = input as NSString
        let fullRange = NSRange(location: 0, length: nsInput.length)
        let matches = tagRegex.matches(in: input, options: [], range: fullRange)

        if matches.isEmpty {
            return [.text(input)]
        }

        var segments: [Segment] = []
        var cursor = 0

        for match in matches {
            let range = match.range
            if range.location > cursor {
                let plain = nsInput.substring(with: NSRange(location: cursor, length: range.location - cursor))
                if !plain.isEmpty {
                    segments.append(.text(plain))
                }
            }
            let tag = nsInput.substring(with: range)
            segments.append(.tag(tag))
            cursor = range.location + range.length
        }

        if cursor < nsInput.length {
            let tail = nsInput.substring(from: cursor)
            if !tail.isEmpty {
                segments.append(.text(tail))
            }
        }

        return segments
    }

    static func stripTags(_ input: String) -> String {
        let joined = parseSegments(input).compactMap { segment -> String? in
            switch segment {
            case .text(let value):
                return value
            case .tag:
                return nil
            }
        }.joined()
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func attributedText(from raw: String, showTags: Bool) -> AttributedString {
        guard showTags else {
            return AttributedString(stripTags(raw))
        }

        var result = AttributedString()
        for segment in parseSegments(raw) {
            switch segment {
            case .text(let value):
                result.append(AttributedString(value))
            case .tag(let tag):
                var attr = AttributedString(" \(tag) ")
                attr.foregroundColor = Color(red: 1.0, green: 0.42, blue: 0.616)
                attr.backgroundColor = Color(red: 1.0, green: 0.42, blue: 0.616).opacity(0.14)
                attr.font = .system(size: 12, weight: .medium, design: .monospaced)
                result.append(attr)
            }
        }
        return result
    }
}

private enum FlexibleDateParser {
    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func decodeIfPresent<K: CodingKey>(
        from container: KeyedDecodingContainer<K>,
        forKey key: K
    ) -> Date? {
        if let timestamp = try? container.decodeIfPresent(Double.self, forKey: key) {
            return Date(timeIntervalSince1970: timestamp)
        }
        if let rawString = try? container.decodeIfPresent(String.self, forKey: key) {
            if let date = isoWithFractional.date(from: rawString) ?? isoBasic.date(from: rawString) {
                return date
            }
            if let numeric = Double(rawString) {
                return Date(timeIntervalSince1970: numeric)
            }
        }
        return nil
    }
}
