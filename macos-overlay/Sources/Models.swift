import AppKit
import Foundation

struct CodableRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(_ rect: CGRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

struct CodablePoint: Codable, Equatable {
    var x: Double
    var y: Double

    init(_ pt: CGPoint) {
        self.x = pt.x
        self.y = pt.y
    }

    var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

struct AppSettings: Codable {
    var readingZone: CodableRect?
    var playbackRate: Double = 1.5
    var highlightOpacity: Double = 0.15
    var autoScrollAtBottom: Bool = false
    var onlyChinese: Bool = true
    var granularity: String = "sentence"
    var voice: String = "zh-CN-XiaoxiaoNeural"
    var capsuleOrigin: CodablePoint?

    static var settingsURL: URL {
        let rootPath = Bundle.main.object(forInfoDictionaryKey: "ReadFlowBackendRoot") as? String
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/ReadFlow")
        let cacheDir = URL(fileURLWithPath: rootPath).appendingPathComponent(".cache")
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        return cacheDir.appendingPathComponent("settings.json")
    }

    static func load() -> AppSettings {
        let url = settingsURL
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return AppSettings()
        }
        return decoded
    }

    func save() {
        let url = AppSettings.settingsURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

struct OCRLinePayload: Codable {
    let text: String
    let bbox: [Double]
    let char_boxes: [[Double]]
}

struct SegmentModel: Codable {
    let id: String
    let raw_text: String
    let spoken_text: String
    let rects: [[Double]]
    let skip_auto: Bool
    let fingerprint: String
    let kind: String
}

struct AnalyzeRequestPayload: Codable {
    let lines: [OCRLinePayload]
    let only_chinese: Bool
    let clean_citations: Bool
    let granularity: String
    let recent_fingerprints: [String]
}

struct AnalyzeResponsePayload: Codable {
    let segments: [SegmentModel]
    let recommended_start_index: Int
}

struct TTSRequestPayload: Codable {
    let text: String
    let voice: String
}

struct TTSResponsePayload: Codable {
    let audio_path: String
    let cached: Bool
    let engine_used: String
}

struct VoiceOption: Codable {
    let id: String
    let label: String
    let engine: String
}

struct TTSConfigStatusPayload: Codable {
    let configured: Bool
    let aliyun_configured: Bool?
    let active_mode: String
    let has_api_key: Bool
    let api_key_masked: String
    let app_id: String
    let has_access_token: Bool
    let access_token_masked: String
    let resource_id: String?
    let default_voice: String
    let has_aliyun_api_key: Bool?
    let aliyun_api_key_masked: String?
    let aliyun_model: String?
    let aliyun_default_voice: String?
}

struct TTSConfigUpdatePayload: Codable {
    let provider: String
    let mode: String
    let api_key: String
    let app_id: String
    let access_token: String
    let resource_id: String
    let aliyun_api_key: String
    let aliyun_model: String
    let clear_keys: Bool
}

struct TTSConfigSaveResponsePayload: Codable {
    let ok: Bool
    let configured: Bool
    let aliyun_configured: Bool?
    let active_mode: String
}

enum ScreenCoords {
    /// Always use screens[0] (origin 0,0 in AppKit), never NSScreen.main.
    static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 900
    }

    /// Convert AppKit global rect (bottom-left of primary screen) to Quartz CG global rect (top-left).
    static func appKitToCG(_ rect: CGRect) -> CGRect {
        let h = primaryScreenHeight
        return CGRect(
            x: rect.origin.x,
            y: h - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Convert AppKit global point (bottom-left of primary screen) to Quartz CG global point (top-left).
    static func appKitToCG(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Convert zone-normalized rect [nx0, ny0, nx1, ny1] (top-left origin) to AppKit global rect.
    static func normToAppKit(_ norm: [Double], in zone: CGRect, dyNorm: CGFloat = 0) -> CGRect {
        guard norm.count == 4 else { return .zero }
        let nx0 = CGFloat(norm[0])
        let ny0 = CGFloat(norm[1]) + dyNorm
        let nx1 = CGFloat(norm[2])
        let ny1 = CGFloat(norm[3]) + dyNorm
        return CGRect(
            x: zone.minX + nx0 * zone.width,
            y: zone.maxY - ny1 * zone.height,
            width: max(0, (nx1 - nx0) * zone.width),
            height: max(0, (ny1 - ny0) * zone.height)
        )
    }

    /// Convert AppKit global point to zone-normalized [nx, ny] (top-left origin).
    static func appKitToNorm(_ pt: CGPoint, in zone: CGRect) -> CGPoint {
        CGPoint(
            x: (pt.x - zone.minX) / max(zone.width, 1),
            y: (zone.maxY - pt.y) / max(zone.height, 1)
        )
    }

    /// Find screen containing point (or center of rect), defaulting to primary screen.
    static func screen(for rect: CGRect) -> NSScreen {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let hit = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return hit
        }
        return NSScreen.screens.first ?? NSScreen.main!
    }
}
