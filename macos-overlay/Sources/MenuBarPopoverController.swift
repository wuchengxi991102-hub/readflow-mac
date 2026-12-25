import AppKit
import Combine
import SwiftUI

// MARK: - Observable View Model

final class ReadFlowMenuViewModel: ObservableObject {
    @Published var statusBadge: String = "待命"
    @Published var sentencePreview: String = "框选阅读区域即可连续跟读"
    @Published var hasActiveSentence: Bool = false
    @Published var hasSegments: Bool = false
    @Published var isPlaying: Bool = false
    @Published var hasZone: Bool = false
    @Published var playbackRate: Double = 1.5
    @Published var highlightOpacity: Double = 0.15
    @Published var onlyChinese: Bool = true
    @Published var granularity: String = "sentence"
    @Published var selectedVoice: String = "zh-CN-XiaoxiaoNeural"
    @Published var voices: [VoiceOption] = [
        VoiceOption(id: "zh-CN-XiaoxiaoNeural", label: "晓晓 · 自然女声", engine: "edge"),
        VoiceOption(id: "zh-CN-YunxiNeural", label: "云希 · 清爽男声", engine: "edge"),
        VoiceOption(id: "zh-CN-XiaoyiNeural", label: "晓伊 · 柔和女声", engine: "edge"),
        VoiceOption(id: "zh-CN-YunjianNeural", label: "云健 · 沉稳男声", engine: "edge"),
        VoiceOption(id: "macos-say", label: "系统离线语音", engine: "macos"),
    ]
    @Published var hasScreenPerm: Bool = true
    @Published var progressLabel: String = ""
    @Published var showSettings: Bool = false
    @Published var showVoiceList: Bool = false
    @Published var showApiConfig: Bool = false
    @Published var apiProvider: String = "aliyun" // "aliyun" | "doubao"
    @Published var apiConfigured: Bool = false
    @Published var aliyunConfigured: Bool = false
    @Published var apiMode: String = "v3"
    @Published var apiKeyInput: String = ""
    @Published var apiKeyMasked: String = ""
    @Published var doubaoResourceId: String = "seed-tts-2.0"
    @Published var aliyunKeyInput: String = ""
    @Published var aliyunKeyMasked: String = ""
    @Published var aliyunModel: String = "qwen-audio-3.1-tts-flash"
    @Published var appIdInput: String = ""
    @Published var accessTokenInput: String = ""
    @Published var accessTokenMasked: String = ""
    @Published var apiSaving: Bool = false
    @Published var apiTesting: Bool = false
    @Published var apiFeedback: String = ""
    @Published var apiFeedbackIsError: Bool = false

    // Action hooks
    var onSelectZone: (() -> Void)?
    var onAdjustZone: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onPrev: (() -> Void)?
    var onNext: (() -> Void)?
    var onSpeedChange: ((Double) -> Void)?
    var onOpacityChange: ((Double) -> Void)?
    var onOnlyChineseChange: ((Bool) -> Void)?
    var onGranularityChange: ((String) -> Void)?
    var onVoiceChange: ((String) -> Void)?
    var onSaveApiConfig: (() -> Void)?
    var onTestApiVoice: (() -> Void)?
    var onClearApiConfig: (() -> Void)?
    var onOpenWebSettings: (() -> Void)?
    var onPopoverOpened: (() -> Void)?
    var onRequestScreenPerm: (() -> Void)?
    var onRelaunchApp: (() -> Void)?
    var onQuit: (() -> Void)?
    var onLayoutChange: (() -> Void)?
    var onActivateForInput: (() -> Void)?
}

// MARK: - French Macaron Pastel Palette

private struct MacaronTheme {
    // Vanilla milk cream card
    let canvas = Color(red: 0.992, green: 0.984, blue: 0.973) // #FDFBF8
    let outerRim = Color(red: 0.850, green: 0.790, blue: 0.860).opacity(0.55)
    let divider = Color(red: 0.860, green: 0.825, blue: 0.895).opacity(0.55)

    // Oat lavender milk track
    let track = Color(red: 0.953, green: 0.941, blue: 0.969) // #F3F0F7

    // High-contrast cocoa-plum inks
    let ink = Color(red: 0.212, green: 0.196, blue: 0.247)       // #36323F
    let inkMuted = Color(red: 0.475, green: 0.451, blue: 0.525)  // #797386
    let inkSubtle = Color(red: 0.635, green: 0.612, blue: 0.682) // #A29CAE

    // Sakura Rose Macaron (Play)
    let sakuraStart = Color(red: 0.988, green: 0.835, blue: 0.875) // #FCD5DF
    let sakuraEnd = Color(red: 0.969, green: 0.729, blue: 0.788)   // #F7BAC9
    let sakuraInk = Color(red: 0.412, green: 0.141, blue: 0.220)   // #692438
    let sakuraDot = Color(red: 0.945, green: 0.545, blue: 0.655)

    // Pistachio Mint Macaron (Pause / Active toggles)
    let mintStart = Color(red: 0.824, green: 0.957, blue: 0.902) // #D2F4E6
    let mintEnd = Color(red: 0.718, green: 0.914, blue: 0.835)   // #B7E9D5
    let mintInk = Color(red: 0.106, green: 0.341, blue: 0.263)   // #1B5743
    let mintToggleOn = Color(red: 0.525, green: 0.835, blue: 0.722) // #86D5B8

    // Baby Sky Blueberry Macaron (Zone Select)
    let skyStart = Color(red: 0.863, green: 0.937, blue: 0.992) // #DCEFFD
    let skyEnd = Color(red: 0.780, green: 0.894, blue: 0.988)   // #C7E4FC
    let skyInk = Color(red: 0.141, green: 0.294, blue: 0.451)   // #244B73

    // Creamy Apricot Almond (Prev / Next buttons)
    let almond = Color(red: 0.957, green: 0.937, blue: 0.918)    // #F4EFEA
    let almondInk = Color(red: 0.290, green: 0.267, blue: 0.345) // #4A4458

    // Taro Lavender Macaron (Active speed thumb)
    let taro = Color(red: 0.886, green: 0.847, blue: 0.988)      // #E2D8FC
    let taroInk = Color(red: 0.271, green: 0.180, blue: 0.471)   // #452E78

    // Lemon Butter Macaron (Opacity slider)
    let lemon = Color(red: 0.965, green: 0.824, blue: 0.345)     // #F6D258

    // Peach-Lemon Permission Strip
    let peachFill = Color(red: 1.0, green: 0.941, blue: 0.839)   // #FFF0D6
    let peachInk = Color(red: 0.478, green: 0.294, blue: 0.071)  // #7A4B12

    // Off toggle fill
    let toggleOff = Color(red: 0.894, green: 0.875, blue: 0.925) // #E4DFEC
}

// MARK: - Pure SwiftUI Custom Controls

private struct MacaronSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let trackColor: Color
    let fillColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let norm = CGFloat(min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound))))
            let knobSize: CGFloat = 14
            let knobX = norm * (w - knobSize)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .frame(height: 5)
                Capsule()
                    .fill(fillColor)
                    .frame(width: max(5, knobX + knobSize * 0.5), height: 5)
                Circle()
                    .fill(Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: Color.black.opacity(0.16), radius: 2.5, y: 1)
                    .offset(x: knobX)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let frac = Double(min(1, max(0, (g.location.x - knobSize * 0.5) / max(1, w - knobSize))))
                        value = range.lowerBound + frac * (range.upperBound - range.lowerBound)
                    }
            )
        }
        .frame(height: 18)
    }
}

private struct MacaronToggle: View {
    @Binding var isOn: Bool
    let offColor: Color
    let onColor: Color

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? onColor : offColor)
                    .frame(width: 32, height: 18)
                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .padding(2)
                    .shadow(color: Color.black.opacity(0.14), radius: 1.2, y: 0.6)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - SwiftUI Popover View (Always-Visible Transport Bar + Macaron Calm)

struct ReadFlowPopoverView: View {
    @ObservedObject var vm: ReadFlowMenuViewModel

    private let presets: [Double] = [1.0, 1.25, 1.5, 1.75, 2.0]
    private let t = MacaronTheme()

    private func formatRate(_ r: Double) -> String {
        let rounded = (r * 100).rounded() / 100
        if abs(rounded - rounded.rounded()) < 0.001 {
            return String(format: "%.1f×", rounded)
        }
        var s = String(format: "%.2f", rounded)
        while s.hasSuffix("0") { s.removeLast() }
        return s + "×"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Row 1: Header
            HStack(spacing: 8) {
                Circle()
                    .fill(vm.isPlaying ? t.mintToggleOn : t.sakuraDot)
                    .frame(width: 7.5, height: 7.5)

                Text("ReadFlow")
                    .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                    .foregroundColor(t.ink)

                if !vm.progressLabel.isEmpty {
                    Text(vm.progressLabel)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(t.taroInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(t.taro.opacity(0.65)))
                }

                Spacer()

                // Toggle settings drawer
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        vm.showSettings.toggle()
                        if !vm.showSettings {
                            vm.showVoiceList = false
                            vm.showApiConfig = false
                        }
                    }
                    vm.onLayoutChange?()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(vm.showSettings ? t.taroInk : t.inkMuted)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(vm.showSettings ? t.taro.opacity(0.8) : t.track)
                        )
                }
                .buttonStyle(.plain)
                .help("偏好设置")

                Button {
                    vm.onQuit?()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(t.inkMuted)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(t.track))
                }
                .buttonStyle(.plain)
                .help("退出 ReadFlow")
            }

            // Conditional Permission Banner (ONLY shown after a real ScreenCaptureKit error!)
            if !vm.hasScreenPerm {
                HStack(spacing: 6) {
                    Text("需屏幕录制权限")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(t.peachInk)
                        .lineLimit(1)
                    Spacer()
                    Button("已开启·刷新") {
                        vm.onRelaunchApp?()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(t.mintInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(LinearGradient(colors: [t.mintStart, t.mintEnd], startPoint: .top, endPoint: .bottom))
                    )
                    Button("去开启") {
                        vm.onRequestScreenPerm?()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(t.sakuraInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(LinearGradient(colors: [t.sakuraStart, t.sakuraEnd], startPoint: .top, endPoint: .bottom))
                    )
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(t.peachFill)
                )
            }

            // Row 2: Live 1-line preview
            Text(vm.sentencePreview)
                .font(.system(size: 12, weight: .regular))
                .foregroundColor(vm.hasActiveSentence ? t.ink : t.inkMuted)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Row 3: ALWAYS-VISIBLE Transport Controls (⏮ · ▶ 播放/⏸ 暂停 · ⏭ · 框选)
            HStack(spacing: 7) {
                Button { vm.onPrev?() } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(t.almondInk)
                        .frame(width: 30, height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(t.almond)
                        )
                }
                .buttonStyle(.plain)
                .opacity((vm.hasSegments || vm.isPlaying) ? 1.0 : 0.45)
                .help("上一句")

                Button { vm.onPlayPause?() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 12.5, weight: .bold))
                        Text(vm.isPlaying ? "暂停" : "播放")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundColor(vm.isPlaying ? t.mintInk : t.sakuraInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: vm.isPlaying ? [t.mintStart, t.mintEnd] : [t.sakuraStart, t.sakuraEnd],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .help(vm.isPlaying ? "暂停跟读" : "开始连续跟读")

                Button { vm.onNext?() } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(t.almondInk)
                        .frame(width: 30, height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(t.almond)
                        )
                }
                .buttonStyle(.plain)
                .opacity((vm.hasSegments || vm.isPlaying) ? 1.0 : 0.45)
                .help("下一句")

                Button { vm.onSelectZone?() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("框选")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundColor(t.skyInk)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [t.skyStart, t.skyEnd],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("框选阅读区域并立刻开始")
            }

            // Row 4: Speed Track (Taro Lavender Active Thumb)
            HStack(spacing: 3) {
                ForEach(presets, id: \.self) { val in
                    let selected = abs(val - vm.playbackRate) < 0.03
                    Button {
                        vm.onSpeedChange?(val)
                    } label: {
                        Text(formatRate(val))
                            .font(.system(size: 11.5, weight: selected ? .bold : .medium, design: .monospaced))
                            .foregroundColor(selected ? t.taroInk : t.inkMuted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? t.taro : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(t.track)
            )

            // Collapsible Preferences Drawer
            if vm.showSettings {
                Rectangle()
                    .fill(t.divider)
                    .frame(height: 1)
                    .padding(.vertical, 1)

                VStack(spacing: 11) {
                    // Highlight Opacity Slider (Lemon Butter)
                    HStack(spacing: 10) {
                        Text("荧光浓度")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(t.inkMuted)
                            .frame(width: 52, alignment: .leading)

                        MacaronSlider(
                            value: Binding(
                                get: { vm.highlightOpacity },
                                set: { vm.onOpacityChange?($0) }
                            ),
                            range: 0.05...0.32,
                            trackColor: t.track,
                            fillColor: t.lemon
                        )

                        Text("\(Int(round(vm.highlightOpacity * 100)))%")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(t.ink)
                            .frame(width: 32, alignment: .trailing)
                    }

                    // Expandable Voice Selector
                    VStack(spacing: 5) {
                        HStack(spacing: 10) {
                            Text("朗读音色")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(t.inkMuted)
                                .frame(width: 52, alignment: .leading)

                            Spacer()

                            Button {
                                vm.showVoiceList.toggle()
                                vm.onLayoutChange?()
                            } label: {
                                HStack(spacing: 6) {
                                    Text(vm.voices.first(where: { $0.id == vm.selectedVoice })?.label ?? "晓晓 · 自然女声")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundColor(t.ink)
                                        .lineLimit(1)
                                    Image(systemName: vm.showVoiceList ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(t.inkMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(t.track)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if vm.showVoiceList {
                            VStack(spacing: 2) {
                                ForEach(vm.voices, id: \.id) { v in
                                    let active = (v.id == vm.selectedVoice)
                                    Button {
                                        vm.onVoiceChange?(v.id)
                                        vm.showVoiceList = false
                                        vm.onLayoutChange?()
                                    } label: {
                                        HStack {
                                            Text(v.label)
                                                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                                .foregroundColor(active ? t.taroInk : t.inkMuted)
                                            Spacer()
                                            if active {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundColor(t.taroInk)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(active ? t.taro.opacity(0.75) : Color.clear)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(4)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(t.track)
                            )
                        }
                    }

                    // Doubao TTS API Config Row & Inline Drawer
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Text("语音 API")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(t.inkMuted)
                                .frame(width: 52, alignment: .leading)

                            Spacer()

                            Button {
                                vm.showApiConfig.toggle()
                                vm.apiFeedback = ""
                                if vm.showApiConfig {
                                    vm.showVoiceList = false
                                    vm.onActivateForInput?()
                                }
                                vm.onLayoutChange?()
                            } label: {
                                let anyConfigured = vm.aliyunConfigured || vm.apiConfigured
                                let badgeText: String = {
                                    if vm.aliyunConfigured && vm.apiConfigured { return "阿里+豆包已配" }
                                    if vm.aliyunConfigured { return "阿里百炼已配" }
                                    if vm.apiConfigured { return "豆包已配置" }
                                    return "配置语音 API"
                                }()
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(anyConfigured ? t.mintToggleOn : t.inkSubtle)
                                        .frame(width: 6, height: 6)
                                    Text(badgeText)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundColor(anyConfigured ? t.mintInk : t.ink)
                                    Image(systemName: vm.showApiConfig ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(anyConfigured ? t.mintInk : t.inkMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(anyConfigured ? t.mintStart.opacity(0.85) : t.track)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if vm.showApiConfig {
                            VStack(alignment: .leading, spacing: 7) {
                                // Provider switch: 阿里百炼 | 火山豆包
                                HStack(spacing: 3) {
                                    Button {
                                        vm.apiProvider = "aliyun"
                                        vm.onLayoutChange?()
                                    } label: {
                                        Text("阿里百炼")
                                            .font(.system(size: 11, weight: vm.apiProvider == "aliyun" ? .semibold : .medium))
                                            .foregroundColor(vm.apiProvider == "aliyun" ? t.taroInk : t.inkMuted)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 23)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(vm.apiProvider == "aliyun" ? t.taro : Color.clear)
                                            )
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        vm.apiProvider = "doubao"
                                        vm.apiMode = "v3"
                                        vm.onLayoutChange?()
                                    } label: {
                                        Text("火山豆包")
                                            .font(.system(size: 11, weight: vm.apiProvider == "doubao" ? .semibold : .medium))
                                            .foregroundColor(vm.apiProvider == "doubao" ? t.taroInk : t.inkMuted)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 23)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(vm.apiProvider == "doubao" ? t.taro : Color.clear)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(2)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(t.canvas)
                                )

                                if vm.apiProvider == "aliyun" {
                                    HStack(spacing: 5) {
                                        SecureField(
                                            vm.aliyunKeyMasked.isEmpty ? "粘贴阿里云百炼 Key (sk-...)" : "已保存 \(vm.aliyunKeyMasked)",
                                            text: $vm.aliyunKeyInput
                                        )
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(t.ink)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(Color.white)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(t.divider, lineWidth: 0.8)
                                        )

                                        Button("粘贴") {
                                            if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                                                vm.aliyunKeyInput = s
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundColor(t.skyInk)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(t.skyStart)
                                        )
                                    }

                                    // Visible Model Picker + Editable Model ID
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("当前模型")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundColor(t.inkMuted)

                                        HStack(spacing: 4) {
                                            ForEach([
                                                ("qwen-audio-3.1-tts-flash", "3.1-flash (1M免)"),
                                                ("qwen-audio-3.1-tts-next", "3.1-next (1M免)"),
                                                ("cosyvoice-v3-flash", "cosy-v3")
                                            ], id: \.0) { item in
                                                let active = (vm.aliyunModel == item.0)
                                                Button(item.1) {
                                                    vm.aliyunModel = item.0
                                                }
                                                .buttonStyle(.plain)
                                                .font(.system(size: 9.5, weight: active ? .bold : .medium))
                                                .foregroundColor(active ? t.taroInk : t.inkMuted)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 4)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .fill(active ? t.taro : Color.white)
                                                )
                                            }
                                        }

                                        TextField("模型名称（如 qwen-audio-3.1-tts-flash）", text: $vm.aliyunModel)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundColor(t.ink)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(Color.white)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .strokeBorder(t.divider, lineWidth: 0.8)
                                            )
                                    }
                                } else if vm.apiMode == "v3" {
                                    HStack(spacing: 5) {
                                        SecureField(
                                            vm.apiKeyMasked.isEmpty ? "粘贴火山引擎 X-Api-Key" : "已保存 \(vm.apiKeyMasked)",
                                            text: $vm.apiKeyInput
                                        )
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(t.ink)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(Color.white)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(t.divider, lineWidth: 0.8)
                                        )

                                        Button("粘贴") {
                                            if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                                                vm.apiKeyInput = s
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundColor(t.skyInk)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(t.skyStart)
                                        )
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("模型 Resource ID")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundColor(t.inkMuted)

                                        HStack(spacing: 4) {
                                            ForEach(["seed-tts-2.0", "seed-tts-1.0"], id: \.self) { rid in
                                                let active = (vm.doubaoResourceId == rid)
                                                Button(rid) {
                                                    vm.doubaoResourceId = rid
                                                }
                                                .buttonStyle(.plain)
                                                .font(.system(size: 9.5, weight: active ? .bold : .medium, design: .monospaced))
                                                .foregroundColor(active ? t.taroInk : t.inkMuted)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 4)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .fill(active ? t.taro : Color.white)
                                                )
                                            }
                                        }

                                        TextField("seed-tts-2.0", text: $vm.doubaoResourceId)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundColor(t.ink)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(Color.white)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .strokeBorder(t.divider, lineWidth: 0.8)
                                            )
                                    }
                                } else {
                                    HStack(spacing: 5) {
                                        TextField("App ID", text: $vm.appIdInput)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(t.ink)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(Color.white)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .strokeBorder(t.divider, lineWidth: 0.8)
                                            )

                                        Button("粘贴") {
                                            if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                                                vm.appIdInput = s
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundColor(t.skyInk)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(t.skyStart)
                                        )
                                    }

                                    HStack(spacing: 5) {
                                        SecureField(
                                            vm.accessTokenMasked.isEmpty ? "粘贴 Access Token" : "已保存 \(vm.accessTokenMasked)",
                                            text: $vm.accessTokenInput
                                        )
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(t.ink)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(Color.white)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(t.divider, lineWidth: 0.8)
                                        )

                                        Button("粘贴") {
                                            if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                                                vm.accessTokenInput = s
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundColor(t.skyInk)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(t.skyStart)
                                        )
                                    }
                                }

                                // Action buttons row
                                HStack(spacing: 6) {
                                    Button {
                                        vm.onSaveApiConfig?()
                                    } label: {
                                        Text(vm.apiSaving ? "保存中..." : "保存")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(t.mintInk)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(LinearGradient(colors: [t.mintStart, t.mintEnd], startPoint: .top, endPoint: .bottom))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(vm.apiSaving)

                                    Button {
                                        vm.onTestApiVoice?()
                                    } label: {
                                        Text(vm.apiTesting ? "试听中..." : "试听")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(t.sakuraInk)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(LinearGradient(colors: [t.sakuraStart, t.sakuraEnd], startPoint: .top, endPoint: .bottom))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(vm.apiTesting || vm.apiSaving)

                                    if (vm.apiProvider == "aliyun" && vm.aliyunConfigured) || (vm.apiProvider == "doubao" && vm.apiConfigured) {
                                        Button("清空") {
                                            vm.onClearApiConfig?()
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(t.inkMuted)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(t.almond)
                                        )
                                    }

                                    Spacer()

                                    Button("网页 ↗") {
                                        vm.onOpenWebSettings?()
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(t.skyInk)
                                }

                                if !vm.apiFeedback.isEmpty {
                                    Text(vm.apiFeedback)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(vm.apiFeedbackIsError ? t.sakuraInk : t.mintInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(t.track)
                            )
                        }
                    }

                    // Toggles Row (Mint On)
                    HStack(spacing: 12) {
                        HStack(spacing: 7) {
                            Text("仅读中文")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(t.inkMuted)
                            MacaronToggle(
                                isOn: Binding(
                                    get: { vm.onlyChinese },
                                    set: { vm.onOnlyChineseChange?($0) }
                                ),
                                offColor: t.toggleOff,
                                onColor: t.mintToggleOn
                            )
                        }

                        Spacer()

                        HStack(spacing: 7) {
                            Text("短句高亮")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(t.inkMuted)
                            MacaronToggle(
                                isOn: Binding(
                                    get: { vm.granularity == "clause" },
                                    set: { vm.onGranularityChange?($0 ? "clause" : "sentence") }
                                ),
                                offColor: t.toggleOff,
                                onColor: t.mintToggleOn
                            )
                        }
                    }

                    // Footer tip & adjust zone button
                    HStack {
                        Text("左⌥: 空格播停 · ↑↓倍速 · ←→上下句")
                            .font(.system(size: 10))
                            .foregroundColor(t.inkSubtle)
                            .lineLimit(1)
                        Spacer()
                        if vm.hasZone {
                            Button("微调选区") {
                                vm.onAdjustZone?()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(t.skyInk)
                        }
                    }
                    .padding(.top, 1)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 304)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(t.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(t.outerRim, lineWidth: 1.0)
        )
    }
}

// MARK: - Custom Screen-Clamped Dropdown Panel (Zero Menu Bar Overlap!)

private final class ReadFlowDropdownPanel: NSPanel {
    var onEscape: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 304, height: 174),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }
}

// MARK: - Menu Bar Controller

final class MenuBarPopoverController: NSObject {
    let vm = ReadFlowMenuViewModel()
    private let statusItem: NSStatusItem
    private let panel = ReadFlowDropdownPanel()
    private let hostingView: NSHostingView<ReadFlowPopoverView>
    private var globalDismissMonitor: Any?
    private var localDismissMonitor: Any?
    private var pinnedTopY: CGFloat = 0

    init(settings: AppSettings) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        hostingView = NSHostingView(rootView: ReadFlowPopoverView(vm: vm))
        super.init()

        vm.hasZone = settings.readingZone != nil
        vm.playbackRate = settings.playbackRate
        vm.highlightOpacity = settings.highlightOpacity
        vm.onlyChinese = settings.onlyChinese
        vm.granularity = settings.granularity
        vm.selectedVoice = settings.voice
        // Default true: never falsely nag via stale CGPreflightScreenCaptureAccess cache.
        vm.hasScreenPerm = true

        vm.onLayoutChange = { [weak self] in
            DispatchQueue.main.async {
                self?.resizeKeepingTopPinned(animated: true)
            }
        }

        vm.onActivateForInput = { [weak self] in
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                self?.panel.makeKeyAndOrderFront(nil)
            }
        }

        hostingView.sizingOptions = [.intrinsicContentSize]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView
        panel.onEscape = { [weak self] in self?.closePopover() }

        if let btn = statusItem.button {
            btn.image = makeStatusIcon(playing: false)
            btn.toolTip = "ReadFlow（左键打开面板，右键开始/暂停）"
            btn.target = self
            btn.action = #selector(handleStatusButtonClick(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    var isPopoverShown: Bool { panel.isVisible }

    var popoverWindowFrame: CGRect? {
        guard panel.isVisible else { return nil }
        return panel.frame
    }

    private func measureContentHeight() -> CGFloat {
        hostingView.layoutSubtreeIfNeeded()
        return max(150, ceil(hostingView.fittingSize.height))
    }

    func showPopover() {
        let panelW: CGFloat = 304
        let panelH = measureContentHeight()
        if !vm.hasScreenPerm {
            Task { [weak self] in
                let ok = await VisionScanner.probeCapturePermission()
                if ok {
                    await MainActor.run { [weak self] in
                        self?.setPermissionMissing(false)
                    }
                }
            }
        }

        let mousePt = NSEvent.mouseLocation
        let screen = statusItem.button?.window?.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(mousePt) })
            ?? NSScreen.screens.first!

        // Strictly anchor BELOW the macOS menu bar & notch.
        let menuBarH = max(screen.frame.maxY - screen.visibleFrame.maxY, screen.safeAreaInsets.top, 26)
        let topY = screen.frame.maxY - menuBarH - 8
        pinnedTopY = topY

        var anchorX: CGFloat? = nil
        if let btnWin = statusItem.button?.window,
           btnWin.occlusionState.contains(.visible),
           btnWin.frame.width > 4,
           screen.frame.intersects(btnWin.frame)
        {
            let midX = btnWin.frame.midX
            if screen.safeAreaInsets.top > 0,
               let auxL = screen.auxiliaryTopLeftArea,
               let auxR = screen.auxiliaryTopRightArea
            {
                if midX <= auxL.maxX || midX >= auxR.minX {
                    anchorX = midX
                }
            } else {
                anchorX = midX
            }
        }

        let rawX = (anchorX != nil) ? (anchorX! - panelW * 0.5) : (screen.frame.maxX - panelW - 14)
        let originX = min(max(screen.frame.minX + 12, rawX), screen.frame.maxX - panelW - 12)
        let originY = max(screen.visibleFrame.minY + 12, topY - panelH)

        panel.setFrame(NSRect(x: originX, y: originY, width: panelW, height: panelH), display: true)
        panel.makeKeyAndOrderFront(nil)
        startDismissMonitors()
        vm.onPopoverOpened?()

        // Second-pass layout confirmation on next runloop so dynamic banners never clip rows.
        DispatchQueue.main.async { [weak self] in
            self?.resizeKeepingTopPinned(animated: false)
        }
    }

    private func resizeKeepingTopPinned(animated: Bool) {
        guard panel.isVisible else { return }
        let panelW: CGFloat = 304
        let newH = measureContentHeight()
        let topY = pinnedTopY > 0 ? pinnedTopY : panel.frame.maxY
        let target = NSRect(x: panel.frame.origin.x, y: topY - newH, width: panelW, height: newH)
        if abs(panel.frame.height - newH) > 0.5 || abs(panel.frame.maxY - topY) > 0.5 {
            panel.setFrame(target, display: true, animate: animated)
        }
    }

    func closePopover() {
        stopDismissMonitors()
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    func togglePopover() {
        if panel.isVisible {
            closePopover()
        } else {
            showPopover()
        }
    }

    func setPlaying(_ playing: Bool) {
        vm.isPlaying = playing
        statusItem.button?.image = makeStatusIcon(playing: playing)
    }

    func setHasSegments(_ hasSegments: Bool) {
        vm.hasSegments = hasSegments
    }

    func setStatus(_ badge: String, progress: String = "", preview: String? = nil, active: Bool = false) {
        vm.statusBadge = badge
        vm.progressLabel = progress
        if let preview {
            vm.sentencePreview = preview
            vm.hasActiveSentence = active
        }
        if panel.isVisible {
            DispatchQueue.main.async { [weak self] in
                self?.resizeKeepingTopPinned(animated: false)
            }
        }
    }

    func updateSpeedDisplay(_ rate: Double) {
        vm.playbackRate = rate
    }

    func setHasZone(_ hasZone: Bool) {
        vm.hasZone = hasZone
    }

    func populateVoices(_ voices: [VoiceOption], selectedID: String) {
        vm.voices = voices
        vm.selectedVoice = selectedID
    }

    func setPermissionMissing(_ missing: Bool) {
        vm.hasScreenPerm = !missing
        if panel.isVisible {
            DispatchQueue.main.async { [weak self] in
                self?.resizeKeepingTopPinned(animated: false)
            }
        }
    }

    private func startDismissMonitors() {
        stopDismissMonitors()
        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            let pt = NSEvent.mouseLocation
            if self.panel.frame.contains(pt) { return }
            if let btnFrame = self.statusItem.button?.window?.frame, btnFrame.contains(pt) { return }
            DispatchQueue.main.async {
                self.closePopover()
            }
        }
        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.window == self.panel { return event }
            if event.window == self.statusItem.button?.window { return event }
            return event
        }
    }

    private func stopDismissMonitors() {
        if let globalDismissMonitor {
            NSEvent.removeMonitor(globalDismissMonitor)
            self.globalDismissMonitor = nil
        }
        if let localDismissMonitor {
            NSEvent.removeMonitor(localDismissMonitor)
            self.localDismissMonitor = nil
        }
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let evType = NSApp.currentEvent?.type
        if evType == .rightMouseUp {
            vm.onPlayPause?()
        } else {
            togglePopover()
        }
    }

    private func makeStatusIcon(playing: Bool) -> NSImage? {
        let symbolName = playing ? "waveform" : "book.pages"
        guard let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ReadFlow") else {
            return nil
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: playing ? .semibold : .regular)
        let styled = img.withSymbolConfiguration(cfg) ?? img
        styled.isTemplate = true
        return styled
    }

    // MARK: - Offscreen 2x Retina Preview Renderer (for visual QA)

    @MainActor
    static func renderPreviewImages(to dirPath: String) throws {
        let dir = URL(fileURLWithPath: dirPath)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func snapshot(
            name: String,
            playing: Bool,
            hasPerm: Bool,
            expanded: Bool,
            hasSegments: Bool
        ) throws {
            let vm = ReadFlowMenuViewModel()
            vm.hasZone = true
            vm.hasScreenPerm = hasPerm
            vm.hasSegments = hasSegments
            vm.playbackRate = 2.0
            vm.highlightOpacity = 0.16
            vm.onlyChinese = true
            vm.granularity = "sentence"
            vm.isPlaying = playing
            vm.hasActiveSentence = playing
            vm.progressLabel = playing ? "3/14" : ""
            vm.sentencePreview = playing
                ? "改善肺内递送可显著提高感染肺区的药物沉积浓度"
                : "框选阅读区域即可连续跟读"
            vm.showSettings = expanded

            let backdrop = Color(red: 0.92, green: 0.90, blue: 0.94)
            let view = ReadFlowPopoverView(vm: vm)
                .padding(16)
                .background(backdrop)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            guard let cgImg = renderer.cgImage else {
                throw NSError(domain: "ReadFlowPreview", code: -1, userInfo: [NSLocalizedDescriptionKey: "Render failed for \(name)"])
            }
            let rep = NSBitmapImageRep(cgImage: cgImg)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                throw NSError(domain: "ReadFlowPreview", code: -2, userInfo: [NSLocalizedDescriptionKey: "PNG encode failed for \(name)"])
            }
            try png.write(to: dir.appendingPathComponent("\(name).png"))
            print("[preview] wrote \(name).png (\(cgImg.width)x\(cgImg.height))")
        }

        try snapshot(name: "macaron_idle", playing: false, hasPerm: true, expanded: false, hasSegments: false)
        try snapshot(name: "macaron_perm", playing: false, hasPerm: false, expanded: false, hasSegments: false)
        try snapshot(name: "macaron_playing", playing: true, hasPerm: true, expanded: false, hasSegments: true)
        try snapshot(name: "macaron_expanded", playing: true, hasPerm: true, expanded: true, hasSegments: true)
    }
}
