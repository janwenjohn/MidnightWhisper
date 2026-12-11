import Foundation

/// Tag-safe realtime token forwarder for `wss://api.fish.audio/v1/tts/live`.
/// Forwards LLM tokens immediately to Fish Audio while ensuring `[...]` and `<whisper>...</whisper>`
/// tags are never sent half-open, and triggers `flush` at early punctuation boundaries so speech
/// begins in a fraction of a second instead of waiting for long paragraphs.
struct LiveTTSStreamFlusher: Sendable {
    struct Output: Sendable {
        let textToSend: String
        let shouldFlush: Bool
    }

    private var pendingBuffer: String = ""
    private var visibleCharsSinceLastFlush: Int = 0
    private var hasFlushedOnce: Bool = false

    private static let flushPunctuation: Set<Character> = [
        "，", ",", "。", "！", "!", "？", "?", "；", ";", "…", "\n"
    ]

    mutating func append(_ delta: String) -> Output? {
        guard !delta.isEmpty else { return nil }
        pendingBuffer.append(contentsOf: delta)

        // Only hold text while a `[...]` or `<tag>` delimiter is mid-flight.
        var inSquare = false
        var inAngle = false
        var openScopedTagDepth = 0
        var lastSafeEnd = pendingBuffer.startIndex
        var hitFlushPunctuation = false
        var addedVisibleChars = 0

        var idx = pendingBuffer.startIndex
        while idx < pendingBuffer.endIndex {
            let ch = pendingBuffer[idx]
            let nextIdx = pendingBuffer.index(after: idx)

            if inSquare {
                if ch == "]" {
                    inSquare = false
                    if openScopedTagDepth == 0 {
                        lastSafeEnd = nextIdx
                    }
                }
                idx = nextIdx
                continue
            }

            if inAngle {
                if ch == ">" {
                    inAngle = false
                    if openScopedTagDepth == 0 {
                        lastSafeEnd = nextIdx
                    }
                }
                idx = nextIdx
                continue
            }

            if ch == "[" {
                inSquare = true
                idx = nextIdx
                continue
            }

            if ch == "<" {
                inAngle = true
                if nextIdx < pendingBuffer.endIndex && pendingBuffer[nextIdx] == "/" {
                    openScopedTagDepth = max(0, openScopedTagDepth - 1)
                } else {
                    openScopedTagDepth += 1
                }
                idx = nextIdx
                continue
            }

            if !ch.isWhitespace {
                addedVisibleChars += 1
            }

            if openScopedTagDepth == 0 {
                lastSafeEnd = nextIdx
                let totalVisible = visibleCharsSinceLastFlush + addedVisibleChars
                let minCharsForFlush = hasFlushedOnce ? 10 : 5
                if totalVisible >= minCharsForFlush && Self.flushPunctuation.contains(ch) {
                    hitFlushPunctuation = true
                }
            }

            idx = nextIdx
        }

        guard lastSafeEnd > pendingBuffer.startIndex else {
            return nil
        }

        let toSend = String(pendingBuffer[..<lastSafeEnd])
        pendingBuffer = String(pendingBuffer[lastSafeEnd...])
        visibleCharsSinceLastFlush += addedVisibleChars

        if hitFlushPunctuation {
            visibleCharsSinceLastFlush = 0
            hasFlushedOnce = true
            return Output(textToSend: toSend, shouldFlush: true)
        }
        return Output(textToSend: toSend, shouldFlush: false)
    }

    mutating func flushRemainder() -> String? {
        let tail = pendingBuffer
        pendingBuffer = ""
        visibleCharsSinceLastFlush = 0
        guard !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return tail
    }
}

/// Streaming sentence splitter kept for HTTP fallback & unit tests, protecting `[...]` and `<tag>...</tag>`.
struct SmartSentenceSplitter: Sendable {
    private var buffer: String = ""
    private var hasEmittedFirstClause: Bool = false

    private static let firstClausePauseChars: Set<Character> = [
        "，", ",", "。", "！", "!", "？", "?", "；", ";", "…", "\n"
    ]
    private static let sentenceEndChars: Set<Character> = [
        "。", "！", "!", "？", "?", "；", ";", "\n"
    ]
    private static let softBreakChars: Set<Character> = [
        "，", ",", "、", "…"
    ]

    mutating func append(_ delta: String) -> [String] {
        guard !delta.isEmpty else { return [] }
        buffer.append(contentsOf: delta)
        return extractReadyClauses()
    }

    mutating func flush() -> String? {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        guard !trimmed.isEmpty else { return nil }
        let spoken = TTSTagParser.stripTags(trimmed)
        guard !spoken.isEmpty else { return nil }
        return trimmed
    }

    private mutating func extractReadyClauses() -> [String] {
        var emitted: [String] = []

        while let splitIndex = findNextSafeSplitIndex(in: buffer) {
            let clause = String(buffer[..<splitIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[splitIndex...])

            if !clause.isEmpty && !TTSTagParser.stripTags(clause).isEmpty {
                emitted.append(clause)
                hasEmittedFirstClause = true
            }
        }

        return emitted
    }

    private func findNextSafeSplitIndex(in text: String) -> String.Index? {
        var inSquareBracket = false
        var inAngleBracket = false
        var openScopedTagDepth = 0
        var visibleCharCount = 0

        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            let nextIdx = text.index(after: idx)

            if inSquareBracket {
                if ch == "]" {
                    inSquareBracket = false
                }
                idx = nextIdx
                continue
            }

            if inAngleBracket {
                if ch == ">" {
                    inAngleBracket = false
                }
                idx = nextIdx
                continue
            }

            if ch == "[" {
                inSquareBracket = true
                idx = nextIdx
                continue
            }

            if ch == "<" {
                inAngleBracket = true
                if nextIdx < text.endIndex && text[nextIdx] == "/" {
                    openScopedTagDepth = max(0, openScopedTagDepth - 1)
                } else {
                    openScopedTagDepth += 1
                }
                idx = nextIdx
                continue
            }

            if !ch.isWhitespace {
                visibleCharCount += 1
            }

            if openScopedTagDepth == 0 {
                if !hasEmittedFirstClause {
                    if visibleCharCount >= 5 && Self.firstClausePauseChars.contains(ch) {
                        return nextIdx
                    }
                } else {
                    if visibleCharCount >= 8 && Self.sentenceEndChars.contains(ch) {
                        return nextIdx
                    }
                    if visibleCharCount >= 18 && Self.softBreakChars.contains(ch) {
                        return nextIdx
                    }
                }
            }

            idx = nextIdx
        }

        return nil
    }
}
