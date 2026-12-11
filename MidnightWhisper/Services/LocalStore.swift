import Foundation
import UIKit

/// Local sandbox persistence for Personas, multi-window ChatSessions, ChatMessages,
/// custom uploaded persona avatars (`Documents/Avatars/`), and archived MP3 clips (`Documents/Audio/`).
final class LocalStore: @unchecked Sendable {
    static let shared = LocalStore()

    private let fm = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let avatarCache = NSCache<NSString, UIImage>()

    private var documentsDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var storeDir: URL {
        documentsDir.appendingPathComponent("MidnightWhisperStore", isDirectory: true)
    }

    private var messagesDir: URL {
        storeDir.appendingPathComponent("Messages", isDirectory: true)
    }

    private var avatarsDir: URL {
        documentsDir.appendingPathComponent("Avatars", isDirectory: true)
    }

    private var audioRootDir: URL {
        documentsDir.appendingPathComponent("Audio", isDirectory: true)
    }

    private var personasFileURL: URL {
        storeDir.appendingPathComponent("personas.json")
    }

    private var sessionsFileURL: URL {
        storeDir.appendingPathComponent("sessions.json")
    }

    private var ttsModelsFileURL: URL {
        storeDir.appendingPathComponent("tts_models.json")
    }

    private var voicePresetsFileURL: URL {
        storeDir.appendingPathComponent("voice_presets.json")
    }

    init() {
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        decoder = JSONDecoder()
        ensureDirectories()
    }

    private func ensureDirectories() {
        for dir in [storeDir, messagesDir, avatarsDir, audioRootDir] {
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }

    // MARK: - Personas

    func loadPersonas() -> [Persona] {
        guard let data = try? Data(contentsOf: personasFileURL),
              let decoded = try? decoder.decode([Persona].self, from: data),
              !decoded.isEmpty else {
            savePersonas(Persona.presets)
            return Persona.presets
        }
        return decoded.sorted { $0.sortOrder < $1.sortOrder }
    }

    func savePersonas(_ personas: [Persona]) {
        ensureDirectories()
        if let data = try? encoder.encode(personas) {
            try? data.write(to: personasFileURL, options: .atomic)
        }
    }

    // MARK: - Global TTS Models & Voice Presets

    func loadTTSModels() -> [FishTTSModelConfig] {
        guard let data = try? Data(contentsOf: ttsModelsFileURL),
              let decoded = try? decoder.decode([FishTTSModelConfig].self, from: data),
              !decoded.isEmpty else {
            saveTTSModels(FishTTSModelConfig.defaults)
            return FishTTSModelConfig.defaults
        }
        return decoded
    }

    func saveTTSModels(_ models: [FishTTSModelConfig]) {
        ensureDirectories()
        if let data = try? encoder.encode(models) {
            try? data.write(to: ttsModelsFileURL, options: .atomic)
        }
    }

    func loadVoicePresets() -> [FishVoicePreset] {
        guard let data = try? Data(contentsOf: voicePresetsFileURL),
              let decoded = try? decoder.decode([FishVoicePreset].self, from: data) else {
            saveVoicePresets(FishVoicePreset.defaults)
            return FishVoicePreset.defaults
        }
        return decoded
    }

    func saveVoicePresets(_ presets: [FishVoicePreset]) {
        ensureDirectories()
        if let data = try? encoder.encode(presets) {
            try? data.write(to: voicePresetsFileURL, options: .atomic)
        }
    }

    // MARK: - Sessions

    func loadSessions() -> [ChatSession] {
        guard let data = try? Data(contentsOf: sessionsFileURL),
              let decoded = try? decoder.decode([ChatSession].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveSessions(_ sessions: [ChatSession]) {
        ensureDirectories()
        if let data = try? encoder.encode(sessions) {
            try? data.write(to: sessionsFileURL, options: .atomic)
        }
    }

    // MARK: - Messages

    private func messagesFileURL(sessionId: String) -> URL {
        let safeId = sessionId.replacingOccurrences(of: "/", with: "_")
        return messagesDir.appendingPathComponent("\(safeId).json")
    }

    func loadMessages(sessionId: String) -> [ChatMessage] {
        let url = messagesFileURL(sessionId: sessionId)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode([ChatMessage].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveMessages(_ messages: [ChatMessage], sessionId: String) {
        ensureDirectories()
        let url = messagesFileURL(sessionId: sessionId)
        if let data = try? encoder.encode(messages) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func deleteSessionData(sessionId: String) {
        try? fm.removeItem(at: messagesFileURL(sessionId: sessionId))
        let sessionAudioDir = audioDir(sessionId: sessionId)
        try? fm.removeItem(at: sessionAudioDir)
    }

    func deleteAllChatsAndAudio() {
        try? fm.removeItem(at: sessionsFileURL)
        try? fm.removeItem(at: messagesDir)
        try? fm.removeItem(at: audioRootDir)
        ensureDirectories()
    }

    // MARK: - Audio Archive (`Documents/Audio/<session_id>/<message_id>_<seq>.mp3`)

    private func audioDir(sessionId: String) -> URL {
        let safeId = sessionId.replacingOccurrences(of: "/", with: "_")
        return audioRootDir.appendingPathComponent(safeId, isDirectory: true)
    }

    @discardableResult
    func saveAudioClip(
        data: Data,
        sessionId: String,
        messageId: String,
        seq: Int,
        fileExtension: String = "mp3"
    ) -> AudioFileItem? {
        ensureDirectories()
        let dir = audioDir(sessionId: sessionId)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let safeMsg = messageId.replacingOccurrences(of: "/", with: "_")
        let safeExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let ext = safeExt.isEmpty ? "mp3" : safeExt
        let filename = "\(safeMsg)_\(seq).\(ext)"
        let fileURL = dir.appendingPathComponent(filename)
        do {
            try data.write(to: fileURL, options: .atomic)
            return AudioFileItem(filename: filename, url: nil, seq: seq, duration: nil)
        } catch {
            return nil
        }
    }

    func loadAudioClip(sessionId: String, filename: String) -> Data? {
        let url = audioDir(sessionId: sessionId).appendingPathComponent(filename)
        return try? Data(contentsOf: url)
    }

    func deleteAudioClip(sessionId: String, filename: String) {
        let url = audioDir(sessionId: sessionId).appendingPathComponent(filename)
        try? fm.removeItem(at: url)
    }

    // MARK: - Avatar Storage (`Documents/Avatars/<persona_id>.jpg`)

    func saveAvatarImage(_ image: UIImage, personaId: String) -> String? {
        ensureDirectories()
        let resized = cropAndResizeSquare(image: image, targetSize: 512)
        guard let jpegData = resized.jpegData(compressionQuality: 0.85) else { return nil }
        let safeId = personaId.replacingOccurrences(of: "/", with: "_")
        let filename = "\(safeId)_\(Int(Date().timeIntervalSince1970)).jpg"
        let fileURL = avatarsDir.appendingPathComponent(filename)
        do {
            try jpegData.write(to: fileURL, options: .atomic)
            avatarCache.setObject(resized, forKey: filename as NSString)
            return filename
        } catch {
            return nil
        }
    }

    func loadAvatarImage(filename: String?) -> UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if let cached = avatarCache.object(forKey: filename as NSString) {
            return cached
        }
        let fileURL = avatarsDir.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: fileURL),
              let image = UIImage(data: data) else {
            return nil
        }
        avatarCache.setObject(image, forKey: filename as NSString)
        return image
    }

    func deleteAvatarImage(filename: String?) {
        guard let filename, !filename.isEmpty else { return }
        avatarCache.removeObject(forKey: filename as NSString)
        let fileURL = avatarsDir.appendingPathComponent(filename)
        try? fm.removeItem(at: fileURL)
    }

    private func cropAndResizeSquare(image: UIImage, targetSize: CGFloat) -> UIImage {
        let side = min(image.size.width, image.size.height)
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1.0
        let target = CGSize(width: targetSize, height: targetSize)
        let renderer = UIGraphicsImageRenderer(size: target, format: rendererFormat)
        return renderer.image { _ in
            let scale = targetSize / max(1, side)
            let drawWidth = image.size.width * scale
            let drawHeight = image.size.height * scale
            let originX = (targetSize - drawWidth) / 2.0
            let originY = (targetSize - drawHeight) / 2.0
            image.draw(in: CGRect(x: originX, y: originY, width: drawWidth, height: drawHeight))
        }
    }

    // MARK: - Storage Usage

    func totalMediaStorageBytes() -> Int64 {
        directorySize(at: audioRootDir) + directorySize(at: avatarsDir)
    }

    func formattedMediaStorageSize() -> String {
        let bytes = totalMediaStorageBytes()
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func directorySize(at url: URL) -> Int64 {
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
