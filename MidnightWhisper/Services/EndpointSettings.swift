import Foundation

/// 从应用包资源读取构建期可选注入的 `PrivateConfig/key` 与 `PrivateConfig/local_overrides.json`，
/// 开源版本无私有文件时自动回退至通用默认配置，并支持在设置页自定义覆盖。
enum AppConfigStore {
    private struct BundledLocalOverrides: Decodable {
        let defaultSplashBaseURL: String?
        let defaultTTSPrompt: String?

        enum CodingKeys: String, CodingKey {
            case defaultSplashBaseURL = "default_splash_base_url"
            case defaultTTSPrompt = "default_tts_prompt"
        }
    }

    static let defaultFishAudioBaseURL = "https://api.fish.audio"
    static let openSourceDefaultSplashBaseURL = "http://192.168.1.100:8000/v1"

    private static let bundledOverrides: BundledLocalOverrides? = {
        guard let url = Bundle.main.url(forResource: "local_overrides", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(BundledLocalOverrides.self, from: data) else {
            return nil
        }
        return decoded
    }()

    static var defaultSplashBaseURL: String {
        if let override = bundledOverrides?.defaultSplashBaseURL?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        return openSourceDefaultSplashBaseURL
    }

    static var bundledDefaultTTSPromptOverride: String? {
        guard let override = bundledOverrides?.defaultTTSPrompt?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !override.isEmpty else {
            return nil
        }
        return override
    }

    private static let fishDefaultsId = "wl_fish_custom_override"
    private static let splashDefaultsId = "wl_splash_optional_key"

    static var defaultBundleValue: String {
        guard let url = Bundle.main.url(forResource: "key", withExtension: nil),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var effectiveFishKey: String {
        if let custom = UserDefaults.standard.string(forKey: fishDefaultsId)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return defaultBundleValue
    }

    static var hasCustomFishKey: Bool {
        !(UserDefaults.standard.string(forKey: fishDefaultsId)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
    }

    static var hasDefaultBundleValue: Bool {
        !defaultBundleValue.isEmpty
    }

    static func setCustomFishKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: fishDefaultsId)
        } else {
            UserDefaults.standard.set(trimmed, forKey: fishDefaultsId)
        }
    }

    static var splashAPIKey: String {
        UserDefaults.standard.string(forKey: splashDefaultsId)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func setSplashAPIKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: splashDefaultsId)
        } else {
            UserDefaults.standard.set(trimmed, forKey: splashDefaultsId)
        }
    }
}
