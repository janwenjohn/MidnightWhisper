import XCTest
@testable import MidnightWhisper

final class MidnightWhisperTests: XCTestCase {

    // MARK: - TTSTagParser

    func testTTSTagParserStripsBracketAndAngleTags() {
        let raw = "[温柔轻声]辛苦啦，怎么又忙到这么晚呀……[叹气]快休息一下，<whisper>今晚我都陪着你。</whisper>"
        let stripped = TTSTagParser.stripTags(raw)
        XCTAssertEqual(stripped, "辛苦啦，怎么又忙到这么晚呀……快休息一下，今晚我都陪着你。")
    }

    func testTTSTagParserSegmentsPreserveOrder() {
        let raw = "[低声贴耳]你好<sigh>世界</sigh>"
        let segments = TTSTagParser.parseSegments(raw)
        XCTAssertEqual(segments, [
            .tag("[低声贴耳]"),
            .text("你好"),
            .tag("<sigh>"),
            .text("世界"),
            .tag("</sigh>")
        ])
    }

    // MARK: - WAVEncoder

    func testWAVEncoderProducesValidRIFFHeader() {
        let pcm = Data(repeating: 0x01, count: 3200) // 100ms at 16kHz 16-bit mono
        let wav = WAVEncoder.encodePCM16(pcm, sampleRate: 16_000, channels: 1)

        XCTAssertEqual(wav.count, 44 + pcm.count)
        XCTAssertEqual(String(data: wav.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: wav.subdata(in: 12..<16), encoding: .ascii), "fmt ")
        XCTAssertEqual(String(data: wav.subdata(in: 36..<40), encoding: .ascii), "data")

        let dataSize = wav.subdata(in: 40..<44).withUnsafeBytes {
            $0.load(as: UInt32.self).littleEndian
        }
        XCTAssertEqual(dataSize, UInt32(pcm.count))
    }

    // MARK: - Models & WebSocket Serialization

    func testPersonaDecodingWithDefaults() throws {
        let json = """
        {
          "id": "p-1",
          "name": "林晚",
          "reference_id": "ref_12345",
          "tts_model": "s3-pro",
          "temperature": 0.85
        }
        """.data(using: .utf8)!

        let persona = try JSONDecoder().decode(Persona.self, from: json)
        XCTAssertEqual(persona.id, "p-1")
        XCTAssertEqual(persona.name, "林晚")
        XCTAssertEqual(persona.voiceId, "ref_12345")
        XCTAssertEqual(persona.ttsModel, "s3-pro")
        XCTAssertEqual(persona.reasoningEffort, "none")
        XCTAssertEqual(persona.temperature, 0.85, accuracy: 0.001)
    }

    func testChatMessageDecodesStringAndObjectAudioFiles() throws {
        let jsonStringArray = """
        {
          "id": "m-1",
          "turn_id": "t-1",
          "role": "assistant",
          "content_raw": "[轻笑]你好呀",
          "audio_files": ["chunk_0.mp3", "/api/audio/sess1/chunk_1.mp3"]
        }
        """.data(using: .utf8)!

        let msg1 = try JSONDecoder().decode(ChatMessage.self, from: jsonStringArray)
        XCTAssertEqual(msg1.contentDisplay, "你好呀")
        XCTAssertEqual(msg1.audioFiles.count, 2)
        XCTAssertEqual(msg1.audioFiles[0].filename, "chunk_0.mp3")
        XCTAssertEqual(msg1.audioFiles[1].url, "/api/audio/sess1/chunk_1.mp3")

        let jsonObjArray = """
        {
          "id": "m-2",
          "turn_id": "t-2",
          "role": "assistant",
          "content_raw": "晚安",
          "content_display": "晚安",
          "audio_files": [
            {"filename": "seg1.mp3", "seq": 1, "duration": 2.4},
            {"filename": "seg0.mp3", "seq": 0, "duration": 1.6}
          ]
        }
        """.data(using: .utf8)!

        let msg2 = try JSONDecoder().decode(ChatMessage.self, from: jsonObjArray)
        XCTAssertEqual(msg2.audioFiles.map(\.filename), ["seg0.mp3", "seg1.mp3"])
        XCTAssertEqual(msg2.audioDuration ?? 0, 4.0, accuracy: 0.01)
    }

    func testWSOutgoingAndIncomingRoundTrip() throws {
        let outgoing = WSOutgoingMessage.abort(turnId: "turn-xyz")
        let encoded = try outgoing.encodeJSONString()
        let dict = try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any]
        XCTAssertEqual(dict?["type"] as? String, "abort")
        XCTAssertEqual(dict?["turn_id"] as? String, "turn-xyz")

        let chunkJSON = """
        {
          "type": "audio_chunk",
          "turn_id": "turn-1",
          "seq": 2,
          "format": "mp3",
          "data_b64": "AAAA"
        }
        """
        let event = try WSIncomingEvent.parse(from: chunkJSON)
        guard case .audioChunk(let payload) = event else {
            return XCTFail("Expected audioChunk event")
        }
        XCTAssertEqual(payload.turnId, "turn-1")
        XCTAssertEqual(payload.seq, 2)
        XCTAssertEqual(payload.format, "mp3")
        XCTAssertEqual(payload.dataB64, "AAAA")
    }

    // MARK: - APIClient URL Helpers

    func testURLNormalizationAndWebSocketConversion() {
        XCTAssertEqual(APIClient.normalizeBaseURL(" 192.168.1.100:8080/ "), "http://192.168.1.100:8080")
        XCTAssertEqual(APIClient.normalizeBaseURL("http://100.64.0.12:8080///"), "http://100.64.0.12:8080")

        let wsLan = APIClient.webSocketURL(baseURL: "http://192.168.1.100:8080/", sessionId: "sess-1")
        XCTAssertEqual(wsLan?.absoluteString, "ws://192.168.1.100:8080/ws/sess-1")

        let wsTailscale = APIClient.webSocketURL(baseURL: "100.92.10.5:8080", sessionId: "abc")
        XCTAssertEqual(wsTailscale?.absoluteString, "ws://100.92.10.5:8080/ws/abc")

        let wss = APIClient.webSocketURL(baseURL: "https://gateway.local:8443", sessionId: "s1")
        XCTAssertEqual(wss?.absoluteString, "wss://gateway.local:8443/ws/s1")
    }

    // MARK: - AudioStreamPlayer Turn Gating & Interrupt

    func testAudioStreamPlayerRejectsStaleTurnAndRotatesOnInterrupt() async {
        let player = AudioStreamPlayer()
        await player.beginTurn("turn-A")
        let currentTurn = await player.activeTurnID
        XCTAssertEqual(currentTurn, "turn-A")

        // Stale turn chunk should be ignored
        let staleResult = await player.enqueueChunk(
            turnId: "turn-OLD",
            seq: 0,
            format: "wav",
            data: WAVEncoder.encodePCM16(Data(repeating: 0, count: 640))
        )
        XCTAssertNil(staleResult)

        // Interrupt immediately rotates activeTurnID and returns oldTurnID
        let interruptedTurn = await player.interrupt()
        XCTAssertEqual(interruptedTurn, "turn-A")
        let rotatedTurn = await player.activeTurnID
        XCTAssertNotEqual(rotatedTurn, "turn-A")
        XCTAssertFalse(player.isPlayingNow)
    }

    // MARK: - V3 SmartSentenceSplitter

    func testSmartSentenceSplitterProtectsBracketAndXMLTags() {
        var splitter = SmartSentenceSplitter()

        // Bracket tag should not split inside `[...]` even if long or punctuated
        let c1 = splitter.append("[轻笑，低声贴耳]")
        XCTAssertTrue(c1.isEmpty)

        // First clause >= 6 visible chars with pause char emits intact tag + text
        let c2 = splitter.append("这么晚还没睡呀，")
        XCTAssertEqual(c2, ["[轻笑，低声贴耳]这么晚还没睡呀，"])

        // <whisper>...</whisper> scoped tag must stay together across deltas and punctuation
        XCTAssertTrue(splitter.append("<whisper>过来，").isEmpty)
        XCTAssertTrue(splitter.append("贴近一点。").isEmpty)
        let c3 = splitter.append("</whisper>好不好？")
        XCTAssertEqual(c3, ["<whisper>过来，贴近一点。</whisper>好不好？"])

        // Remaining pure tag flushes to nil
        XCTAssertTrue(splitter.append(" [叹气] ").isEmpty)
        XCTAssertNil(splitter.flush())
    }

    func testSmartSentenceSplitterFlushEmitsTrailingSpokenClause() {
        var splitter = SmartSentenceSplitter()
        XCTAssertTrue(splitter.append("你好").isEmpty)
        XCTAssertEqual(splitter.flush(), "你好")
        XCTAssertNil(splitter.flush())
    }

    // MARK: - V3 AppConfigStore & Bundle Key

    func testAppConfigStoreLoadsBundleKeyAndSupportsOverride() {
        let previousCustom = AppConfigStore.hasCustomFishKey
        AppConfigStore.setCustomFishKey("")
        defer {
            if !previousCustom {
                AppConfigStore.setCustomFishKey("")
            }
        }

        XCTAssertEqual(AppConfigStore.effectiveFishKey, AppConfigStore.defaultBundleValue)

        AppConfigStore.setCustomFishKey("  custom-override-key-123  ")
        XCTAssertTrue(AppConfigStore.hasCustomFishKey)
        XCTAssertEqual(AppConfigStore.effectiveFishKey, "custom-override-key-123")

        AppConfigStore.setCustomFishKey("")
        XCTAssertFalse(AppConfigStore.hasCustomFishKey)
        XCTAssertEqual(AppConfigStore.effectiveFishKey, AppConfigStore.defaultBundleValue)
    }

    // MARK: - V3 LocalStore & Presets

    func testDefaultPresetsIncludeVoiceAndPureTextPersonas() {
        let presets = Persona.presets
        XCTAssertEqual(presets.count, 3)

        XCTAssertTrue(presets[0].enableVoice)
        XCTAssertEqual(presets[0].voiceId, "befff9abef4d4d48aa51c402bc220b6f")
        XCTAssertEqual(presets[0].ttsModel, "s3-pro-free")

        XCTAssertTrue(presets[1].enableVoice)
        XCTAssertEqual(presets[1].voiceId, "3effd15d464044c18bffa56fc7024225")
        XCTAssertEqual(presets[1].ttsModel, "s3-pro-free")

        XCTAssertFalse(presets[2].enableVoice)
        XCTAssertTrue(presets[2].voiceId.isEmpty)
    }

    func testLocalStoreAvatarResizeMessagesAndCascadeAudioCleanup() {
        let store = LocalStore.shared
        let testPersonaId = "test-persona-\(UUID().uuidString)"
        let testSessionId = "test-session-\(UUID().uuidString)"

        // 1. Create a non-square test UIImage and verify 512x512 JPEG save/load/delete
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400))
        let sourceImg = renderer.image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        let savedAvatarName = store.saveAvatarImage(sourceImg, personaId: testPersonaId)
        XCTAssertNotNil(savedAvatarName)
        let loadedAvatar = store.loadAvatarImage(filename: savedAvatarName)
        XCTAssertNotNil(loadedAvatar)
        if let loadedAvatar {
            XCTAssertEqual(loadedAvatar.size.width, 512, accuracy: 1.0)
            XCTAssertEqual(loadedAvatar.size.height, 512, accuracy: 1.0)
        }
        store.deleteAvatarImage(filename: savedAvatarName)

        // 2. Save messages and MP3 clip, verify load, then cascade delete
        let fakeAudio = Data([0xFF, 0xFB, 0x90, 0xC4, 0x00, 0x01])
        let savedClip = store.saveAudioClip(data: fakeAudio, sessionId: testSessionId, messageId: "msg-1", seq: 0)
        XCTAssertNotNil(savedClip)
        if let savedClip {
            XCTAssertEqual(store.loadAudioClip(sessionId: testSessionId, filename: savedClip.filename), fakeAudio)
        }

        let msg = ChatMessage(
            id: "msg-1",
            turnId: "turn-1",
            role: .assistant,
            reasoningContent: "思考链",
            contentRaw: "[轻笑]测试消息",
            audioFiles: savedClip.map { [$0] } ?? []
        )
        store.saveMessages([msg], sessionId: testSessionId)
        let loadedMsgs = store.loadMessages(sessionId: testSessionId)
        XCTAssertEqual(loadedMsgs.count, 1)
        XCTAssertEqual(loadedMsgs.first?.reasoningContent, "思考链")

        store.deleteSessionData(sessionId: testSessionId)
        XCTAssertTrue(store.loadMessages(sessionId: testSessionId).isEmpty)
        if let savedClip {
            XCTAssertNil(store.loadAudioClip(sessionId: testSessionId, filename: savedClip.filename))
        }
    }

    // MARK: - V3 Live Splash LLM E2E Tests

    func testSplashURLNormalizationAndLiveModelsHealth() async throws {
        XCTAssertEqual(SplashLLMClient.normalizeBaseURL("192.168.1.100:8000/"), "http://192.168.1.100:8000/v1")
        XCTAssertEqual(SplashLLMClient.normalizeBaseURL("http://192.168.1.100:8000/v1///"), "http://192.168.1.100:8000/v1")

        let client = SplashLLMClient()
        let (health, models) = try await client.fetchModelsAndHealth(
            baseURL: AppConfigStore.defaultSplashBaseURL,
            apiKey: nil
        )
        XCTAssertTrue(health.isHealthy)
        XCTAssertFalse(models.isEmpty, "Splash should report at least one loaded model")
    }

    func testSplashLiveStreamChatNoneAndLowReasoningEffort() async throws {
        let client = SplashLLMClient()
        let (_, models) = try await client.fetchModelsAndHealth(
            baseURL: AppConfigStore.defaultSplashBaseURL,
            apiKey: nil
        )
        let modelId = try XCTUnwrap(models.first?.id)

        // 1. reasoning_effort = "none"
        let noneCollector = DeltaCollector()
        try await client.streamChat(
            baseURL: AppConfigStore.defaultSplashBaseURL,
            apiKey: nil,
            model: modelId,
            messages: [["role": "user", "content": "只回复两个字：你好"]],
            temperature: 0.3,
            reasoningEffort: "none"
        ) { delta in
            await noneCollector.append(delta)
        }
        let noneContent = await noneCollector.content
        XCTAssertFalse(noneContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        // 2. reasoning_effort = "low"
        let lowCollector = DeltaCollector()
        try await client.streamChat(
            baseURL: AppConfigStore.defaultSplashBaseURL,
            apiKey: nil,
            model: modelId,
            messages: [["role": "user", "content": "1+1等于几？简短回答"]],
            temperature: 0.3,
            reasoningEffort: "low"
        ) { delta in
            await lowCollector.append(delta)
        }
        let lowContent = await lowCollector.content
        let lowReasoning = await lowCollector.reasoning
        XCTAssertFalse(lowContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(lowReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    // MARK: - V3 Live Fish Audio S3-Pro E2E Tests

    func testFishAudioEndpointNormalizationAndBothPresetsSynthesize() async throws {
        XCTAssertEqual(
            FishAudioTTSClient.ttsEndpointURL(baseURL: "https://api.fish.audio/")?.absoluteString,
            "https://api.fish.audio/v1/tts"
        )
        XCTAssertEqual(
            FishAudioTTSClient.ttsEndpointURL(baseURL: "https://api.fish.audio/v1/tts")?.absoluteString,
            "https://api.fish.audio/v1/tts"
        )

        let apiKey = AppConfigStore.defaultBundleValue
        XCTAssertFalse(apiKey.isEmpty)

        let fishClient = FishAudioTTSClient()
        let player = AudioStreamPlayer()

        for preset in FishVoicePreset.defaults {
            let mp3 = try await fishClient.synthesize(
                text: "[轻笑]测试音色，你好呀。",
                referenceId: preset.id,
                model: FishTTSModelOption.s3ProFree.rawValue,
                apiKey: apiKey,
                baseURL: AppConfigStore.defaultFishAudioBaseURL,
                lowLatencyForPaidModel: true // Must still omit latency: low for s3-pro-free
            )
            XCTAssertGreaterThan(mp3.count, 1024, "Expected valid MP3 payload for preset \(preset.name)")

            let turnId = "fish-test-\(preset.id)"
            await player.beginTurn(turnId)
            let dur = await player.enqueueChunk(turnId: turnId, seq: 0, format: "mp3", data: mp3)
            XCTAssertNotNil(dur)
            XCTAssertGreaterThan(dur ?? 0, 0.1)
            _ = await player.interrupt()
        }
    }

    // MARK: - V3 Full End-to-End Pipeline Test

    func testFullZeroBackendV3PipelineSplashToFishToLocalStoreAndPlayer() async throws {
        let splashClient = SplashLLMClient()
        let fishClient = FishAudioTTSClient()
        let store = LocalStore.shared
        let player = AudioStreamPlayer()

        let (_, models) = try await splashClient.fetchModelsAndHealth(
            baseURL: AppConfigStore.defaultSplashBaseURL,
            apiKey: nil
        )
        let modelId = try XCTUnwrap(models.first?.id)
        let apiKey = AppConfigStore.defaultBundleValue
        XCTAssertFalse(apiKey.isEmpty)

        let testSessionId = "e2e-session-\(UUID().uuidString)"
        let testMsgId = "e2e-msg-\(UUID().uuidString)"
        let testTurnId = "e2e-turn-\(UUID().uuidString)"
        defer {
            store.deleteSessionData(sessionId: testSessionId)
        }

        await player.beginTurn(testTurnId)

        let pipeline = PipelineAccumulator()
        try await splashClient.streamChat(
            baseURL: AppConfigStore.defaultSplashBaseURL,
            apiKey: nil,
            model: modelId,
            messages: [
                ["role": "system", "content": "用中文温柔简短地回复一句话，不超过20字。"],
                ["role": "user", "content": "跟刚下班的我打个招呼吧"]
            ],
            temperature: 0.7,
            reasoningEffort: "none"
        ) { delta in
            if let content = delta.contentDelta, !content.isEmpty {
                await pipeline.append(content)
            }
        }

        var clauses = await pipeline.takeReadyClauses()
        if let trailing = await pipeline.flush() {
            clauses.append(trailing)
        }
        XCTAssertFalse(clauses.isEmpty, "Splash SSE + SmartSentenceSplitter should produce at least one spoken clause")

        var totalDuration: TimeInterval = 0
        var savedFiles: [AudioFileItem] = []

        for (seq, clause) in clauses.enumerated() {
            let mp3 = try await fishClient.synthesize(
                text: clause,
                referenceId: FishVoicePreset.defaults[0].id,
                model: FishTTSModelOption.s3ProFree.rawValue,
                apiKey: apiKey,
                baseURL: AppConfigStore.defaultFishAudioBaseURL,
                lowLatencyForPaidModel: false
            )
            XCTAssertGreaterThan(mp3.count, 500)

            let saved = try XCTUnwrap(store.saveAudioClip(data: mp3, sessionId: testSessionId, messageId: testMsgId, seq: seq))
            XCTAssertEqual(store.loadAudioClip(sessionId: testSessionId, filename: saved.filename), mp3)
            savedFiles.append(saved)

            let dur = await player.enqueueChunk(turnId: testTurnId, seq: seq, format: "mp3", data: mp3)
            totalDuration += dur ?? 0
        }

        await player.markTurnComplete(turnId: testTurnId)
        _ = await player.interrupt()

        XCTAssertFalse(savedFiles.isEmpty)
        XCTAssertGreaterThan(totalDuration, 0.2)

        // Verify cascade cleanup removes audio archive
        store.deleteSessionData(sessionId: testSessionId)
        if let firstFile = savedFiles.first {
            XCTAssertNil(store.loadAudioClip(sessionId: testSessionId, filename: firstFile.filename))
        }
    }

    // MARK: - V3 Realtime WebSocket + 44.1kHz PCM Pipeline Tests

    func testMsgPackCodecRoundTrip() throws {
        let payload = MsgPackValue.map([
            "event": .string("start"),
            "request": .map([
                "format": .string("pcm"),
                "sample_rate": .int(44_100),
                "temperature": .double(0.7),
                "normalize": .bool(true),
                "chunk": .binary(Data([0x01, 0x02, 0x03, 0x04]))
            ])
        ])
        let encoded = MsgPackCodec.encode(payload)
        let decoded = try XCTUnwrap(MsgPackCodec.decode(encoded)?.mapValue)
        XCTAssertEqual(decoded["event"]?.stringValue, "start")
        let req = try XCTUnwrap(decoded["request"]?.mapValue)
        XCTAssertEqual(req["format"]?.stringValue, "pcm")
        XCTAssertEqual(req["chunk"]?.binaryValue, Data([0x01, 0x02, 0x03, 0x04]))
    }

    func testLiveTTSStreamFlusherProtectsTagsAndFlushesEarly() {
        var flusher = LiveTTSStreamFlusher()

        // Half-open square tag should be held until `]`
        XCTAssertNil(flusher.append("[轻"))
        let out1 = flusher.append("笑]你好")
        XCTAssertEqual(out1?.textToSend, "[轻笑]你好")
        XCTAssertEqual(out1?.shouldFlush, false)

        // Reaching >= 5 visible chars + punctuation triggers first flush
        let out2 = flusher.append("呀，今天开心吗？")
        XCTAssertEqual(out2?.textToSend, "呀，今天开心吗？")
        XCTAssertEqual(out2?.shouldFlush, true)

        // Half-open <whisper>...</whisper> scoped tag is buffered until </whisper>, then flushes once >= 10 visible chars hit punctuation
        XCTAssertNil(flusher.append("<whisper>悄悄告诉你"))
        let out3 = flusher.append("</whisper>今晚")
        XCTAssertEqual(out3?.textToSend, "<whisper>悄悄告诉你</whisper>今晚")
        XCTAssertEqual(out3?.shouldFlush, false)

        let out4 = flusher.append("别睡太晚。")
        XCTAssertEqual(out4?.textToSend, "别睡太晚。")
        XCTAssertEqual(out4?.shouldFlush, true)

        XCTAssertNil(flusher.flushRemainder())
    }

    func testAudioStreamPlayerEnqueuePCM16Direct44100HzAndInterrupt() async {
        let player = AudioStreamPlayer()
        let turnId = "pcm-turn-\(UUID().uuidString)"
        await player.beginTurn(turnId)

        // 0.1s of 44.1kHz Int16 mono PCM = 4410 samples * 2 bytes = 8820 bytes
        let pcm = Data(repeating: 0x00, count: 4410 * 2)
        let dur = await player.enqueuePCM16(turnId: turnId, sampleRate: 44_100, data: pcm)
        XCTAssertNotNil(dur)
        XCTAssertEqual(dur ?? 0, 0.1, accuracy: 0.005)
        XCTAssertTrue(player.isPlayingNow)

        // Stale turn PCM must be ignored
        let staleDur = await player.enqueuePCM16(turnId: "stale-turn", sampleRate: 44_100, data: pcm)
        XCTAssertNil(staleDur)

        let interrupted = await player.interrupt()
        XCTAssertEqual(interrupted, turnId)
        XCTAssertFalse(player.isPlayingNow)
    }

    func testLiveFishAudioWebSocketPCMStreamingAndWAVArchive() async throws {
        XCTAssertEqual(
            FishAudioTTSClient.liveWebSocketURL(baseURL: "https://api.fish.audio")?.absoluteString,
            "wss://api.fish.audio/v1/tts/live"
        )

        let apiKey = AppConfigStore.defaultBundleValue
        XCTAssertFalse(apiKey.isEmpty)

        let fishClient = FishAudioTTSClient()
        let player = AudioStreamPlayer()
        let store = LocalStore.shared
        let turnId = "live-ws-\(UUID().uuidString)"
        let sessionId = "live-ws-sess-\(UUID().uuidString)"
        defer { store.deleteSessionData(sessionId: sessionId) }

        await player.beginTurn(turnId)

        let pcmCollector = PCMCollector()
        let liveSession = try fishClient.openLiveSession(
            referenceId: FishVoicePreset.defaults[0].id,
            model: FishTTSModelOption.s3ProFree.rawValue,
            apiKey: apiKey,
            baseURL: AppConfigStore.defaultFishAudioBaseURL,
            lowLatencyForPaidModel: true // Must stay balanced for s3-pro-free
        )

        await liveSession.startReceiving { pcmChunk in
            await pcmCollector.append(pcmChunk)
            let added = await player.enqueuePCM16(
                turnId: turnId,
                sampleRate: Double(FishAudioLiveSession.pcmSampleRate),
                data: pcmChunk
            )
            if let added {
                await pcmCollector.addDuration(added)
            }
        }

        var flusher = LiveTTSStreamFlusher()
        for tok in ["[轻笑]", "你好", "呀，", "实时", "语音", "已经", "连通啦。"] {
            if let out = flusher.append(tok) {
                try await liveSession.sendText(out.textToSend)
                if out.shouldFlush {
                    try await liveSession.sendFlush()
                }
            }
        }
        if let rem = flusher.flushRemainder() {
            try await liveSession.sendText(rem)
        }
        try await liveSession.sendFlush()
        try await liveSession.sendStopAndWait()

        await player.markTurnComplete(turnId: turnId)
        _ = await player.interrupt()

        let fullPCM = await pcmCollector.data
        let totalDur = await pcmCollector.duration
        XCTAssertGreaterThan(fullPCM.count, 8_000, "Live WebSocket should yield 44.1kHz PCM16 audio")
        XCTAssertEqual(fullPCM.count % 2, 0, "PCM16 data must remain even-byte aligned")
        XCTAssertGreaterThan(totalDur, 0.2)

        let wav = WAVEncoder.encodePCM16(fullPCM, sampleRate: UInt32(FishAudioLiveSession.pcmSampleRate), channels: 1)
        let saved = try XCTUnwrap(store.saveAudioClip(data: wav, sessionId: sessionId, messageId: "msg-live", seq: 0, fileExtension: "wav"))
        XCTAssertTrue(saved.filename.hasSuffix(".wav"))
        XCTAssertEqual(store.loadAudioClip(sessionId: sessionId, filename: saved.filename), wav)
    }

    // MARK: - Global TTS Models & Voice Presets Linkage Tests

    @MainActor
    func testGlobalTTSModelsAndVoicePresetsCascadeToPersonas() {
        let store = LocalStore.shared
        let originalModels = store.loadTTSModels()
        let originalVoices = store.loadVoicePresets()
        let originalPersonas = store.loadPersonas()
        defer {
            store.saveTTSModels(originalModels)
            store.saveVoicePresets(originalVoices)
            store.savePersonas(originalPersonas)
        }

        // Seed clean defaults
        store.saveTTSModels(FishTTSModelConfig.defaults)
        store.saveVoicePresets(FishVoicePreset.defaults)
        store.savePersonas(Persona.presets)

        let vm = ChatViewModel()
        XCTAssertEqual(vm.ttsModels.map(\.id), ["s3-pro-free", "s3-pro", "drama-3"])
        XCTAssertEqual(vm.defaultTTSModelId, "s3-pro-free")
        XCTAssertEqual(vm.voicePresets.count, 2)

        // 1. Add custom TTS model and assign to selected persona
        XCTAssertTrue(vm.addTTSModel(id: "s3-custom", note: "测试模型"))
        XCTAssertTrue(vm.ttsModels.contains(where: { $0.id == "s3-custom" }))
        // Duplicate should fail
        XCTAssertFalse(vm.addTTSModel(id: "s3-custom", note: "重复"))

        vm.selectedPersona.ttsModel = "s3-custom"
        if let idx = vm.personas.firstIndex(where: { $0.id == vm.selectedPersona.id }) {
            vm.personas[idx].ttsModel = "s3-custom"
        }

        // 2. Rename model -> cascades to persona
        XCTAssertTrue(vm.updateTTSModel(originalId: "s3-custom", newId: "s3-custom-v2", note: "升级"))
        XCTAssertEqual(vm.selectedPersona.ttsModel, "s3-custom-v2")

        // 3. Delete model -> cascades persona back to default s3-pro-free
        if let customModel = vm.ttsModels.first(where: { $0.id == "s3-custom-v2" }) {
            vm.deleteTTSModel(customModel)
        }
        XCTAssertFalse(vm.ttsModels.contains(where: { $0.id == "s3-custom-v2" }))
        XCTAssertEqual(vm.selectedPersona.ttsModel, "s3-pro-free")

        // 4. Add & edit voice preset -> cascades voiceId to persona & updates display name
        let customVoiceId = "11112222333344445555666677778888"
        let updatedVoiceId = "99998888777766665555444433332222"
        XCTAssertTrue(vm.addVoicePreset(name: "温柔御姐", voiceId: customVoiceId, subtitle: "测试音色"))
        vm.selectedPersona.voiceId = customVoiceId
        if let idx = vm.personas.firstIndex(where: { $0.id == vm.selectedPersona.id }) {
            vm.personas[idx].voiceId = customVoiceId
        }
        XCTAssertEqual(vm.voiceDisplayName(for: vm.selectedPersona), "温柔御姐")

        XCTAssertTrue(vm.updateVoicePreset(originalId: customVoiceId, name: "温柔御姐Pro", newVoiceId: updatedVoiceId, subtitle: "新备注"))
        XCTAssertEqual(vm.selectedPersona.voiceId, updatedVoiceId)
        XCTAssertEqual(vm.voiceDisplayName(for: vm.selectedPersona), "温柔御姐Pro")
    }

    // MARK: - First-Launch User Password Setup & Background Lock Mode Tests

    @MainActor
    func testInitialLaunchPasswordAndBackgroundLockBehavior() {
        let hashKey = "wl_login_password_hash"
        let prevHash = UserDefaults.standard.string(forKey: hashKey)
        UserDefaults.standard.removeObject(forKey: hashKey)
        let vm = ChatViewModel()
        let prevFaceID = vm.faceIDLockEnabled
        defer {
            vm.faceIDLockEnabled = prevFaceID
            if let prevHash {
                UserDefaults.standard.set(prevHash, forKey: hashKey)
            } else {
                UserDefaults.standard.removeObject(forKey: hashKey)
            }
        }

        // 1. Fresh install starts locked in .setup mode
        XCTAssertTrue(vm.isAppLocked)
        XCTAssertEqual(vm.lockMode, .setup)
        XCTAssertFalse(vm.hasConfiguredPassword)

        // 2. Short or mismatched setup rejected
        XCTAssertFalse(vm.setupInitialPassword("123", confirm: "123"))
        XCTAssertFalse(vm.setupInitialPassword("test1234", confirm: "test5678"))
        XCTAssertTrue(vm.isAppLocked)

        // 3. Valid setup saves hashed password & unlocks
        XCTAssertTrue(vm.setupInitialPassword("test1234", confirm: "test1234"))
        XCTAssertFalse(vm.isAppLocked)
        XCTAssertTrue(vm.hasConfiguredPassword)
        XCTAssertTrue(vm.hasCompletedInitialLogin)

        // 4. Subsequent cold launch starts in .password mode and rejects wrong passcode
        let coldVM = ChatViewModel()
        XCTAssertEqual(coldVM.lockMode, .password)
        XCTAssertFalse(coldVM.unlockWithPassword("wrong-pass"))
        XCTAssertTrue(coldVM.unlockWithPassword("test1234"))
        XCTAssertFalse(coldVM.isAppLocked)

        // 5. Background return with Face ID disabled -> requires password
        coldVM.faceIDLockEnabled = false
        coldVM.lockForBackgroundReturn()
        XCTAssertTrue(coldVM.isAppLocked)
        XCTAssertEqual(coldVM.lockMode, .password)

        // 6. Background return with Face ID enabled -> uses biometric mode (with password fallback)
        XCTAssertTrue(coldVM.unlockWithPassword("test1234"))
        coldVM.faceIDLockEnabled = true
        coldVM.lockForBackgroundReturn()
        XCTAssertTrue(coldVM.isAppLocked)
        XCTAssertEqual(coldVM.lockMode, .biometric)

        coldVM.switchLockToPasswordFallback()
        XCTAssertEqual(coldVM.lockMode, .password)
        coldVM.switchLockToBiometricIfAllowed()
        XCTAssertEqual(coldVM.lockMode, .biometric)
    }

    // MARK: - Global TTS Prompt & Structured System Prompt Merge Tests

    @MainActor
    func testGlobalTTSPromptDefaultAndStructuredMerge() {
        let key = "wl_global_tts_prompt"
        let prev = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer {
            if let prev {
                UserDefaults.standard.set(prev, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        let vm = ChatViewModel()
        XCTAssertEqual(vm.ttsSystemPrompt, Persona.defaultGlobalTTSPrompt)
        XCTAssertTrue(vm.ttsSystemPrompt.contains("Fish Audio S3 Pro / Drama 3"))
        XCTAssertTrue(vm.ttsSystemPrompt.contains("每个标签限2-8个字"))
        XCTAssertTrue(vm.ttsSystemPrompt.contains("每次回复最多使用2个方括号标签"))
        XCTAssertTrue(vm.ttsSystemPrompt.contains("<whisper>耳语</whisper>"))
        XCTAssertTrue(vm.ttsSystemPrompt.contains("<forceful>用力</forceful>"))

        // 1. Voice synthesis ON -> structured two-section merge (角色设定 first, 音色合成 second)
        let merged = ChatViewModel.buildMergedSystemPrompt(
            personaPrompt: "你是林晚，温柔细腻。",
            ttsPrompt: vm.ttsSystemPrompt,
            includeTTSPrompt: true
        )
        let roleRange = merged.range(of: "## 角色设定")
        let ttsRange = merged.range(of: "## 音色合成与语音演绎规范")
        XCTAssertNotNil(roleRange)
        XCTAssertNotNil(ttsRange)
        if let roleRange, let ttsRange {
            XCTAssertLessThan(roleRange.lowerBound, ttsRange.lowerBound)
        }
        XCTAssertTrue(merged.contains("你是林晚，温柔细腻。"))
        XCTAssertTrue(merged.contains("Fish Audio S3 Pro / Drama 3"))

        // 2. Voice synthesis OFF -> persona prompt only, no TTS synthesis rules
        let textOnly = ChatViewModel.buildMergedSystemPrompt(
            personaPrompt: "你是代码助手。",
            ttsPrompt: vm.ttsSystemPrompt,
            includeTTSPrompt: false
        )
        XCTAssertEqual(textOnly, "你是代码助手。")

        // 3. Edit & reset global TTS prompt
        vm.ttsSystemPrompt = "自定义语音合成规范"
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "自定义语音合成规范")
        vm.resetTTSSystemPromptToDefault()
        XCTAssertEqual(vm.ttsSystemPrompt, Persona.defaultGlobalTTSPrompt)
    }

    // MARK: - Message Delete & Cascade Regeneration Tests

    @MainActor
    func testDeleteSingleMessageAndCascadeRegeneration() async {
        let store = LocalStore.shared
        let vm = ChatViewModel()
        let testSession = ChatSession(personaId: vm.selectedPersona.id, title: "重生成测试")
        vm.sessions.insert(testSession, at: 0)
        vm.currentSession = testSession
        defer {
            store.deleteSessionData(sessionId: testSession.id)
            vm.sessions.removeAll { $0.id == testSession.id }
            store.saveSessions(vm.sessions)
        }

        let clip1 = store.saveAudioClip(data: Data([0x01, 0x02]), sessionId: testSession.id, messageId: "a1", seq: 0, fileExtension: "wav")
        let clip2 = store.saveAudioClip(data: Data([0x03, 0x04]), sessionId: testSession.id, messageId: "a2", seq: 0, fileExtension: "wav")
        let clip3 = store.saveAudioClip(data: Data([0x05, 0x06]), sessionId: testSession.id, messageId: "a3", seq: 0, fileExtension: "wav")

        let u1 = ChatMessage(id: "u1", turnId: "t1", role: .user, contentRaw: "第一句")
        let a1 = ChatMessage(id: "a1", turnId: "t1", role: .assistant, contentRaw: "第一回复", audioFiles: clip1.map { [$0] } ?? [])
        let u2 = ChatMessage(id: "u2", turnId: "t2", role: .user, contentRaw: "第二句")
        let a2 = ChatMessage(id: "a2", turnId: "t2", role: .assistant, contentRaw: "第二回复", audioFiles: clip2.map { [$0] } ?? [])
        let u3 = ChatMessage(id: "u3", turnId: "t3", role: .user, contentRaw: "第三句")
        let a3 = ChatMessage(id: "a3", turnId: "t3", role: .assistant, contentRaw: "第三回复", audioFiles: clip3.map { [$0] } ?? [])

        vm.messages = [u1, a1, u2, a2, u3, a3]
        store.saveMessages(vm.messages, sessionId: testSession.id)

        // 1. Delete single message a3 -> only a3 removed & clip3 deleted
        await vm.deleteMessage(a3)
        XCTAssertEqual(vm.messages.map(\.id), ["u1", "a1", "u2", "a2", "u3"])
        if let clip3 {
            XCTAssertNil(store.loadAudioClip(sessionId: testSession.id, filename: clip3.filename))
        }

        // 2. Following count check for a2 (u3 follows it)
        XCTAssertEqual(vm.followingMessageCountForRegeneration(of: a2), 1)
        XCTAssertEqual(vm.followingMessageCountForRegeneration(of: u2), 1)

        // 3. Prepare regeneration on a2 -> deletes u2, a2, u3 (all following), preserves u1 & a1, returns "第二句"
        let promptToRerun = vm.prepareRegeneration(for: a2)
        XCTAssertEqual(promptToRerun, "第二句")
        XCTAssertEqual(vm.messages.map(\.id), ["u1", "a1"])
        if let clip2 {
            XCTAssertNil(store.loadAudioClip(sessionId: testSession.id, filename: clip2.filename))
        }
        if let clip1 {
            XCTAssertNotNil(store.loadAudioClip(sessionId: testSession.id, filename: clip1.filename))
        }

        // 4. Prepare regeneration on u1 -> deletes u1 & a1, returns "第一句"
        let firstPrompt = vm.prepareRegeneration(for: u1)
        XCTAssertEqual(firstPrompt, "第一句")
        XCTAssertTrue(vm.messages.isEmpty)
        if let clip1 {
            XCTAssertNil(store.loadAudioClip(sessionId: testSession.id, filename: clip1.filename))
        }
    }
}

private actor PCMCollector {
    private(set) var data = Data()
    private(set) var duration: TimeInterval = 0

    func append(_ chunk: Data) {
        data.append(chunk)
    }

    func addDuration(_ d: TimeInterval) {
        duration += d
    }
}

private actor DeltaCollector {
    private(set) var content: String = ""
    private(set) var reasoning: String = ""

    func append(_ delta: SplashDeltaEvent) {
        if let c = delta.contentDelta {
            content += c
        }
        if let r = delta.reasoningDelta {
            reasoning += r
        }
    }
}

private actor PipelineAccumulator {
    private var splitter = SmartSentenceSplitter()
    private var ready: [String] = []

    func append(_ delta: String) {
        ready.append(contentsOf: splitter.append(delta))
    }

    func takeReadyClauses() -> [String] {
        let out = ready
        ready.removeAll()
        return out
    }

    func flush() -> String? {
        splitter.flush()
    }
}
