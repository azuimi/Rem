import AppKit
import RemCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let remPauseHotKey = Notification.Name("RemPauseHotKey")
    static let remHotKeyChanged = Notification.Name("RemHotKeyChanged")
}

// MARK: - Theme (colors from the app icon: night blue, violet nightcap, moonlight, sky-blue stripes)

enum RemTheme {
    static let night = Color(red: 0.106, green: 0.145, blue: 0.322)
    static let indigo = Color(red: 0.20, green: 0.25, blue: 0.58)
    static let violet = Color(red: 0.56, green: 0.36, blue: 0.94)
    static let lavender = Color(red: 0.85, green: 0.83, blue: 1.0)
    static let sky = Color(red: 0.61, green: 0.80, blue: 0.98)
    static let ember = Color(red: 0.80, green: 0.42, blue: 0.31)
    static let accent = Color(red: 0.47, green: 0.32, blue: 0.88)

    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }

    static let page = dynamic(NSColor(srgbRed: 0.955, green: 0.955, blue: 0.96, alpha: 1),
                              NSColor(srgbRed: 0.10, green: 0.10, blue: 0.105, alpha: 1))
    static let card = dynamic(.white, NSColor(srgbRed: 0.15, green: 0.15, blue: 0.185, alpha: 1))
    static let cardBorder = dynamic(NSColor(white: 0, alpha: 0.06), NSColor(white: 1, alpha: 0.07))
    static let code = Color(red: 0.08, green: 0.10, blue: 0.20)
}

enum MainTab: String, CaseIterable, Identifiable {
    case general, prompts, pdf, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "通用"
        case .prompts: return "提示词"
        case .pdf: return "PDF 翻译"
        case .about: return "关于"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .prompts: return "text.bubble.fill"
        case .pdf: return "doc.richtext.fill"
        case .about: return "moon.stars.fill"
        }
    }
    var tileColors: [Color] {
        switch self {
        case .general: return [RemTheme.indigo, RemTheme.night]
        case .prompts: return [RemTheme.violet, RemTheme.accent]
        case .pdf: return [RemTheme.sky, Color(red: 0.32, green: 0.52, blue: 0.92)]
        case .about: return [RemTheme.lavender.opacity(0.9), RemTheme.violet]
        }
    }
}

final class PanelState: ObservableObject {
    @Published var tab: MainTab = .general
}

/// The main window. Built only when opened and released when closed, so SwiftUI costs no memory
/// while you're just reading and translating.
final class MainPanelController: NSObject, NSWindowDelegate {
    static let shared = MainPanelController()
    private var window: NSWindow?
    private let state = PanelState()

    var isVisible: Bool { window?.isVisible ?? false }

    func show(_ tab: MainTab? = nil) {
        if let tab { state.tab = tab }
        if window == nil {
            let host = NSHostingController(rootView: MainPanelView().environmentObject(state).tint(RemTheme.accent))
            let w = NSWindow(contentViewController: host)
            w.title = "Rem"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbarStyle = .unified
            w.setContentSize(NSSize(width: 900, height: 680))
            w.minSize = NSSize(width: 780, height: 540)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { self.window?.makeFirstResponder(nil) }   // don't jump into the API key field
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { self.window = nil }
    }
}

struct MainPanelView: View {
    @EnvironmentObject var state: PanelState

    var body: some View {
        NavigationSplitView {
            // own rows instead of List selection: the system list always highlights in the system blue
            VStack(alignment: .leading, spacing: 2) {
                SidebarHeader()
                ForEach(MainTab.allCases) { t in SidebarRow(tab: t, selected: state.tab == t) { state.tab = t } }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .navigationSplitViewColumnWidth(min: 180, ideal: 196, max: 240)
        } detail: {
            Group {
                switch state.tab {
                case .general: GeneralPage()
                case .prompts: PromptsPage()
                case .pdf: PDFPage()
                case .about: AboutPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PageBackdrop())
        }
    }
}

struct SidebarHeader: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Rem").font(.system(size: 15, weight: .bold, design: .rounded))
                Text("划词 · PDF 翻译").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.top, 22)
        .padding(.bottom, 14)
    }
}

struct SidebarRow: View {
    let tab: MainTab
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                TabTile(tab: tab)
                Text(tab.title).font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? RemTheme.accent.opacity(0.16) : (hover ? Color.primary.opacity(0.05) : .clear)))
            .foregroundStyle(selected ? RemTheme.accent : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct TabTile: View {
    let tab: MainTab
    var body: some View {
        Image(systemName: tab.symbol)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: tab.tileColors, startPoint: .top, endPoint: .bottom)))
    }
}

// MARK: - Building blocks

/// The system's Liquid Glass (NSGlassEffectView) inside SwiftUI.
struct LiquidGlass: NSViewRepresentable {
    var cornerRadius: CGFloat = 22
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> NSView { Glass.surface(content: NSView(), cornerRadius: cornerRadius) }

    /// Lighter tint than the translation popup: here the glass is decoration, so let the glow show through.
    func updateNSView(_ view: NSView, context: Context) {
        guard view.className.contains("GlassEffect") else { return }
        let tint = scheme == .dark ? NSColor(srgbRed: 0.10, green: 0.10, blue: 0.13, alpha: 0.35) : NSColor(white: 1, alpha: 0.18)
        view.setValue(tint, forKey: "tintColor")
    }
}

/// Page background: plain neutral gray.
struct PageBackdrop: View {
    var body: some View { RemTheme.page.ignoresSafeArea() }
}

/// Liquid Glass banner at the top of every page.
struct HeroHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 28, weight: .bold, design: .rounded))
                Text(subtitle).font(.system(size: 14)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: 104)
        .background(LiquidGlass(cornerRadius: 24))
    }
}

/// Scrollable page: glass banner + cards.
struct Page<Trailing: View, Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HeroHeader(title: title, subtitle: subtitle) { trailing }
                content
            }
            .padding(.horizontal, 26)
            .padding(.top, 16)
            .padding(.bottom, 28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Titled card of rows.
struct Card<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(RemTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(RemTheme.cardBorder))
        }
    }
}

/// One setting: label on the left, control on the right.
struct Row<Control: View>: View {
    let label: String
    var symbol: String? = nil
    var divider = true
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                if let symbol {
                    Image(systemName: symbol).foregroundStyle(RemTheme.accent).frame(width: 20)
                }
                Text(label).font(.system(size: 13))
                Spacer(minLength: 16)
                control
            }
            .frame(minHeight: 28)
            .padding(.vertical, 9)
            if divider { Divider() }
        }
    }
}

/// Right-hand value text in a row.
struct Value: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).foregroundStyle(.secondary) }
}

struct StatTile: View {
    let symbol: String, title: String, value: String
    var note: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(RemTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(RemTheme.cardBorder))
    }
}

/// Capsule segmented control in Rem's colors.
struct PillPicker<T: Hashable>: View {
    let options: [(value: T, title: String, symbol: String?)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.value) { opt in
                let on = selection == opt.value
                Button { withAnimation(.easeOut(duration: 0.15)) { selection = opt.value } } label: {
                    HStack(spacing: 5) {
                        if let s = opt.symbol { Image(systemName: s) }
                        Text(opt.title)
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .background(Capsule().fill(on ? AnyShapeStyle(LinearGradient(colors: [RemTheme.violet, RemTheme.accent], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Color.clear)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

struct PrimaryButton: View {
    let title: String
    var symbol: String? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .background(Capsule().fill(LinearGradient(colors: [RemTheme.violet, RemTheme.indigo], startPoint: .leading, endPoint: .trailing)))
            .opacity(enabled ? 1 : 0.4)
            .shadow(color: RemTheme.violet.opacity(enabled ? 0.35 : 0), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }
}

struct GradientProgress: View {
    let value: Double            // 0…1
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: [RemTheme.violet, RemTheme.sky], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(10, g.size.width * min(1, value)))
            }
        }
        .frame(height: 8)
        .animation(.easeOut(duration: 0.35), value: value)
    }
}

struct HeroSymbol: View {
    let name: String
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 40, weight: .medium))
            .foregroundStyle(LinearGradient(colors: [RemTheme.violet, RemTheme.indigo], startPoint: .top, endPoint: .bottom))
    }
}

// MARK: - 通用

struct GeneralPage: View {
    @AppStorage(Settings.Key.model) private var model = "deepseek-flash"
    @AppStorage(Settings.Key.thinking) private var thinking = false
    @AppStorage(Settings.Key.autoTerms) private var autoTerms = false
    @AppStorage(Settings.Key.stripCitations) private var stripCitations = true
    @AppStorage(Settings.Key.phraseMaxWords) private var maxWords = 4
    @AppStorage(Settings.Key.translateSingleWords) private var singleWords = false
    @State private var keyInput = ""
    @State private var keySaved = APIKeyStore.get() != nil
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Page(title: "Rem", subtitle: "划词翻译 · PDF 翻译") {
            EmptyView()
        } content: {
            HStack(spacing: 12) {
                let today = CostTracker.today()
                StatTile(symbol: "sun.max", title: "今天", value: String(format: "¥%.3f", today.yuan), note: "\(today.calls) 次")
                StatTile(symbol: "sum", title: "累计", value: String(format: "¥%.2f", CostTracker.total))
                StatTile(symbol: "cpu", title: "模型", value: model.contains("pro") ? "V4 Pro" : "V4.1 Flash")
            }

            Card(title: "快捷键") {
                Row(label: "划词翻译", divider: false) { HotKeyRecorder() }
            }

            Card(title: "模型") {
                Row(label: "模型") {
                    Picker("", selection: $model) {
                        ForEach(Settings.models, id: \.id) { m in Text(m.name).tag(m.id) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 240)
                }
                Row(label: "深度思考", divider: false) {
                    Toggle("", isOn: $thinking).labelsHidden().toggleStyle(.switch)
                }
            }

            Card(title: "DeepSeek API Key") {
                Row(label: keySaved ? "已保存" : "未设置", symbol: keySaved ? "checkmark.seal.fill" : "key.fill", divider: false) {
                    HStack(spacing: 8) {
                        SecureField(keySaved ? "替换为新的 Key" : "sk-…", text: $keyInput)
                            .textFieldStyle(.roundedBorder).frame(width: 220)
                        Button("保存") {
                            keySaved = APIKeyStore.set(keyInput) || keySaved
                            keyInput = ""
                        }
                        .fixedSize()
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        Link(destination: URL(string: "https://platform.deepseek.com/api_keys")!) {
                            Image(systemName: "arrow.up.right.square")
                        }
                        .help("打开 DeepSeek 开放平台")
                    }
                }
            }

            Card(title: "划词") {
                Row(label: "自动解释术语") { Toggle("", isOn: $autoTerms).labelsHidden().toggleStyle(.switch) }
                Row(label: "去掉引用编号") { Toggle("", isOn: $stripCitations).labelsHidden().toggleStyle(.switch) }
                Row(label: "短语最多 \(maxWords) 个词") { Stepper("", value: $maxWords, in: 1...8).labelsHidden() }
                Row(label: "单词也调用大模型", divider: false) {
                    Toggle("", isOn: $singleWords).labelsHidden().toggleStyle(.switch)
                }
            }

            Card(title: "系统") {
                Row(label: "开机启动", divider: false) {
                    Toggle("", isOn: $launchAtLogin).labelsHidden().toggleStyle(.switch)
                        .onChange(of: launchAtLogin) { on in
                            do {
                                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            } catch {
                                launchAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
            }
        }
    }
}

/// Click "修改", press a new combination; Esc cancels.
struct HotKeyRecorder: View {
    @AppStorage("hotKey.display") private var display = "⌘D"
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Text(recording ? "请按新的组合键" : display)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(recording ? RemTheme.accent.opacity(0.18) : Color.primary.opacity(0.07)))
            Button(recording ? "取消" : "修改") { recording ? stop() : start() }
            if !recording && display != "⌘D" {
                Button("恢复 ⌘D") { save(code: 2, mods: 256, display: "⌘D") }
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private func start() {
        recording = true
        NotificationCenter.default.post(name: .remPauseHotKey, object: nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            handle(e)
            return nil
        }
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        NotificationCenter.default.post(name: .remHotKeyChanged, object: nil)
    }

    private func handle(_ e: NSEvent) {
        if e.keyCode == 53 { stop(); return }                       // Esc
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0, text = ""
        if f.contains(.control) { mods |= 4096; text += "⌃" }
        if f.contains(.option) { mods |= 2048; text += "⌥" }
        if f.contains(.shift) { mods |= 512; text += "⇧" }
        if f.contains(.command) { mods |= 256; text += "⌘" }
        guard mods & (4096 | 2048 | 256) != 0 else { NSSound.beep(); return }   // needs ⌘, ⌥ or ⌃
        save(code: UInt32(e.keyCode), mods: mods, display: text + Self.keyName(e))
        stop()
    }

    private func save(code: UInt32, mods: UInt32, display: String) {
        Settings.hotKey = (code, mods, display)
        self.display = display
        NotificationCenter.default.post(name: .remHotKeyChanged, object: nil)
    }

    private static func keyName(_ e: NSEvent) -> String {
        let special: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                         122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
                                         100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let s = special[e.keyCode] { return s }
        return (e.charactersIgnoringModifiers ?? "?").uppercased()
    }
}

// MARK: - 提示词

struct PromptsPage: View {
    @AppStorage(Settings.Key.thinking) private var thinking = false
    @AppStorage(Settings.Key.model) private var model = "deepseek-flash"
    @State private var module: Module = .translate
    @State private var prompt = ""
    @State private var temperature = 1.3
    @State private var maxTokens = 4096
    @State private var loading = false
    @State private var customized = false
    @State private var testInput = "Given that well-trained DNNs are invaluable assets for AI corporations, they face a growing threat from model embezzlement and unauthorized usage."
    @State private var testOutput = ""
    @State private var testInfo = ""
    @State private var task: StreamTask?

    var body: some View {
        Page(title: "提示词", subtitle: "系统提示词 + 选中的文字") {
            HeroSymbol(name: "text.bubble.fill")
        } content: {
            PillPicker(options: [(Module.translate, "翻译", "sparkles"), (Module.terms, "术语解释", "graduationcap"),
                                 (Module.examples, "AI 例句", "text.quote")], selection: $module)

            Card(title: "系统提示词") {
                TextEditor(text: $prompt)
                    .font(.system(size: 13.5))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 190)
                    .padding(.vertical, 8)
                Divider()
                HStack {
                    if customized {
                        Label("已自定义", systemImage: "pencil.circle.fill").foregroundStyle(RemTheme.ember).font(.system(size: 12))
                    }
                    Spacer()
                    Button("恢复默认") { Settings.resetPrompt(module); load() }.disabled(!customized)
                }
                .padding(.vertical, 10)
            }

            Card(title: "参数") {
                Row(label: "温度") {
                    HStack(spacing: 10) {
                        Slider(value: $temperature, in: 0...2, step: 0.1).frame(width: 220).disabled(thinking)
                        Text(String(format: "%.1f", temperature)).monospacedDigit().foregroundStyle(.secondary).frame(width: 28)
                    }
                }
                Row(label: "最多输出", divider: false) {
                    HStack(spacing: 6) {
                        Value("\(maxTokens) tokens").monospacedDigit()
                        Stepper("", value: $maxTokens, in: 200...8000, step: 200).labelsHidden()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("请求预览").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(previewJSON, forType: .string)
                    } label: { Label("复制", systemImage: "square.on.square") }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 4)
                Text(previewJSON)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(RemTheme.lavender)
                    .textSelection(.enabled)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(RemTheme.code))
            }

            Card(title: "试运行") {
                TextEditor(text: $testInput)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .frame(height: 70)
                    .padding(.vertical, 8)
                Divider()
                HStack(spacing: 12) {
                    PrimaryButton(title: task == nil ? "运行" : "停止", symbol: task == nil ? "play.fill" : "stop.fill") {
                        task == nil ? runTest() : stopTest()
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    if task != nil { ProgressView().controlSize(.small) }
                    Text(testInfo).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                }
                .padding(.vertical, 10)
                if !testOutput.isEmpty {
                    Divider()
                    Text(testOutput).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: module) { _ in stopTest(); load() }
        .onChange(of: prompt) { _ in save() }
        .onChange(of: temperature) { _ in save() }
        .onChange(of: maxTokens) { _ in save() }
        .onDisappear(perform: stopTest)
    }

    private var spec: RequestSpec {
        RequestSpec(model: model, system: prompt, temperature: temperature, maxTokens: maxTokens, thinking: thinking)
    }

    private var previewJSON: String {
        let sample = module == .examples ? "embezzlement" : "（选中的文字）"
        guard let data = try? JSONSerialization.data(withJSONObject: spec.body(text: sample),
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func load() {
        loading = true
        prompt = Settings.prompt(module)
        temperature = Settings.temperature(module)
        maxTokens = Settings.maxTokens(module)
        customized = Settings.isCustomized(module)
        DispatchQueue.main.async { loading = false }
    }

    /// Store only what differs from the built-in defaults.
    private func save() {
        guard !loading else { return }
        let d = UserDefaults.standard
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty || p == module.systemPrompt { d.removeObject(forKey: Settings.Key.prompt(module)) }
        else { d.set(prompt, forKey: Settings.Key.prompt(module)) }
        if abs(temperature - module.temperature) < 0.001 { d.removeObject(forKey: Settings.Key.temperature(module)) }
        else { d.set(temperature, forKey: Settings.Key.temperature(module)) }
        if maxTokens == module.maxTokens { d.removeObject(forKey: Settings.Key.maxTokens(module)) }
        else { d.set(maxTokens, forKey: Settings.Key.maxTokens(module)) }
        customized = Settings.isCustomized(module)
    }

    private func runTest() {
        guard let key = APIKeyStore.get() else { testInfo = "未设置 API Key"; return }
        testOutput = ""
        testInfo = "请求中…"
        let t0 = Date()
        var first: TimeInterval?
        let model = spec.model
        task = Engine.shared.client.stream(spec: spec, text: testInput, apiKey: key, onDelta: { d in
            if first == nil { first = Date().timeIntervalSince(t0) }
            testOutput += d
        }, onFinish: { result in
            task = nil
            switch result {
            case .success(let u):
                let cost = u.map { Pricing.cost($0, at: Date(), model: model) } ?? 0
                if let u { CostTracker.add(u, model: model) }
                testInfo = String(format: "首字 %.2fs · 共 %.2fs · ¥%.5f", first ?? 0, Date().timeIntervalSince(t0), cost)
            case .failure(let e):
                testInfo = e.localizedDescription
            }
        })
    }

    private func stopTest() {
        task?.cancel()
        task = nil
    }
}

// MARK: - PDF 翻译

struct PDFPage: View {
    @ObservedObject private var job = PDFTranslator.shared
    @AppStorage(Settings.Key.pdfOutput) private var output = "both"
    @AppStorage(Settings.Key.pdfGlossary) private var glossary = true
    @AppStorage(Settings.Key.pdfOutputDir) private var outputDir = ""
    @AppStorage(Settings.Key.model) private var model = "deepseek-flash"
    @State private var file: URL?
    @State private var pages = 0
    @State private var fileSize = ""
    @State private var allPages = true
    @State private var range = ""
    @State private var targeted = false
    private let engineFound = PDFTranslator.enginePython() != nil

    var body: some View {
        Page(title: "PDF 翻译", subtitle: "整篇翻译，公式和图表保持原样") {
            HeroSymbol(name: "doc.richtext.fill")
        } content: {
            if !engineFound {
                Card(title: "未安装翻译引擎") {
                    Row(label: "在终端运行", divider: false) {
                        Text("uv tool install pdf2zh-next").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }

            dropZone

            Card(title: "选项") {
                Row(label: "页码") {
                    HStack(spacing: 10) {
                        if !allPages {
                            TextField("", text: $range, prompt: Text("如 1-5, 8"))
                                .textFieldStyle(.roundedBorder).frame(width: 120)
                        }
                        PillPicker(options: [(true, pages > 0 ? "全部 \(pages) 页" : "全部", nil), (false, "指定页码", nil)],
                                   selection: $allPages)
                    }
                }
                Row(label: "输出") {
                    PillPicker(options: [("dual", "双语对照", "rectangle.split.2x1"), ("mono", "纯译文", "doc.text"),
                                         ("both", "两者", nil)], selection: $output)
                }
                Row(label: "术语表") { Toggle("", isOn: $glossary).labelsHidden().toggleStyle(.switch) }
                Row(label: "保存到", divider: pages > 0) {
                    HStack(spacing: 8) {
                        Value(outputDir.isEmpty ? "原文件旁" : (outputDir as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                        Button("更改") { chooseOutputDir() }
                        if !outputDir.isEmpty { Button("还原") { outputDir = "" } }
                    }
                }
                if pages > 0 {
                    let n = allPages ? pages : max(1, Self.countPages(range, total: pages))
                    Row(label: "预计费用", divider: false) {
                        Text(String(format: "约 ¥%.2f", PDFTranslator.estimate(pages: n, glossary: glossary, model: model)))
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(RemTheme.accent)
                    }
                }
            }

            progressArea

            if !job.history.isEmpty {
                Card(title: "最近翻译") {
                    ForEach(Array(job.history.prefix(6).enumerated()), id: \.element.id) { i, r in
                        Row(label: r.name, symbol: "doc.richtext", divider: i < min(job.history.count, 6) - 1) {
                            HStack(spacing: 8) {
                                Value(Self.dateText(r.date))
                                if let d = r.dual, FileManager.default.fileExists(atPath: d.path) {
                                    Button("双语") { NSWorkspace.shared.open(d) }
                                }
                                if let m = r.mono, FileManager.default.fileExists(atPath: m.path) {
                                    Button("译文") { NSWorkspace.shared.open(m) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { if file == nil, let f = job.file { setFile(f) } }
    }

    private var dropZone: some View {
        Button(action: chooseFile) {
            HStack(spacing: 18) {
                ZStack {
                    Circle().fill(RemTheme.lavender.opacity(0.35)).frame(width: 60, height: 60)
                    Image(systemName: file == nil ? "arrow.down.doc.fill" : "doc.richtext.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(LinearGradient(colors: [RemTheme.violet, RemTheme.indigo], startPoint: .top, endPoint: .bottom))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(file?.lastPathComponent ?? "拖入 PDF，或点击选择")
                        .font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    if file != nil {
                        Text("\(pages) 页 · \(fileSize)").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 100)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(RemTheme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.6, dash: [7, 5]))
                    .foregroundStyle(targeted ? RemTheme.violet : RemTheme.violet.opacity(0.35))
            )
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.pathExtension.lowercased() == "pdf" { DispatchQueue.main.async { setFile(url) } }
            }
            return true
        }
    }

    @ViewBuilder private var progressArea: some View {
        switch job.phase {
        case .running:
            Card(title: "翻译中") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(job.stage).font(.system(size: 13))
                        Spacer()
                        Text("\(Int(job.percent))%").font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                    GradientProgress(value: job.percent / 100)
                    HStack {
                        Text(Self.duration(job.elapsed)).foregroundStyle(.secondary).monospacedDigit()
                        Spacer()
                        Button("取消", role: .cancel) { job.cancel() }
                    }
                    .font(.system(size: 12))
                }
                .padding(.vertical, 12)
            }
        case .finished:
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Label("完成 · \(Self.duration(job.elapsed)) · \(String(format: "¥%.3f", job.costYuan))",
                          systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13.5, weight: .medium)).foregroundStyle(.green)
                    HStack(spacing: 10) {
                        if let d = job.dualURL { PrimaryButton(title: "打开双语版", symbol: "rectangle.split.2x1") { NSWorkspace.shared.open(d) } }
                        if let m = job.monoURL { Button("打开译文版") { NSWorkspace.shared.open(m) } }
                        if let any = job.dualURL ?? job.monoURL {
                            Button { NSWorkspace.shared.activateFileViewerSelecting([any]) } label: { Image(systemName: "folder") }
                                .help("在访达中显示")
                        }
                        Spacer()
                        startButton
                    }
                }
                .padding(.vertical, 12)
            }
        default:
            VStack(alignment: .leading, spacing: 10) {
                if job.phase == .failed {
                    Label(job.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                HStack { Spacer(); startButton }
            }
        }
    }

    private var startButton: some View {
        PrimaryButton(title: "开始翻译", symbol: "sparkles") {
            guard let f = file else { return }
            job.start(f, options: .init(pages: allPages ? "" : range, output: output, glossary: glossary,
                                        outputDir: PDFTranslator.defaultOutputDir(for: f)))
        }
        .keyboardShortcut(.defaultAction)
        .disabled(file == nil || !engineFound || job.isRunning || (!allPages && range.trimmingCharacters(in: .whitespaces).isEmpty))
    }

    private func setFile(_ url: URL) {
        file = url
        pages = PDFTranslator.pageCount(url)
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        fileSize = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func chooseFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.pdf]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { setFile(u) }
    }

    private func chooseOutputDir() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { outputDir = u.path }
    }

    /// "1-5, 8, 12-" → number of pages (open ranges run to the end).
    static func countPages(_ spec: String, total: Int) -> Int {
        var set = Set<Int>()
        for part in spec.split(separator: ",") {
            let p = part.trimmingCharacters(in: .whitespaces)
            let ends = p.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if ends.count == 1, let a = ends[0] { if (1...total).contains(a) { set.insert(a) } }
            else if ends.count == 2 {
                let a = ends[0] ?? 1, b = ends[1] ?? total
                if a <= b, max(1, a) <= min(total, b) { for i in max(1, a)...min(total, b) { set.insert(i) } }
            }
        }
        return set.count
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 60 ? "\(s / 60) 分 \(s % 60) 秒" : "\(s) 秒"
    }

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "今天 HH:mm" : "M月d日"
        return f.string(from: d)
    }
}

// MARK: - 关于（含工作原理）

struct AboutPage: View {
    @AppStorage(Settings.Key.debugLog) private var debugLog = false
    @AppStorage(Settings.Key.phraseMaxWords) private var maxWords = 4
    @AppStorage(Settings.Key.translateSingleWords) private var singleWords = false
    @AppStorage(Settings.Key.stripCitations) private var stripCitations = true
    @State private var memory = memoryFootprintMB()
    @State private var sample = "Given that well-trained DNNs are invaluable assets for AI corporations, they face a growing threat from model embezzle-\nment and unauthorized usage [15, 24, 65]. Deep Neural Net\nworks …"

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }

    var body: some View {
        Page(title: "Rem", subtitle: "版本 \(version)") {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
        } content: {
            Card(title: "识别规则") {
                Row(label: "单个单词", symbol: "character.book.closed") { Value(singleWords ? "本地词典 + 大模型" : "本地词典") }
                Row(label: maxWords >= 2 ? "2–\(maxWords) 个词" : "短语", symbol: "text.word.spacing") { Value("词典 + 大模型") }
                Row(label: "句子、段落", symbol: "text.alignleft", divider: false) { Value("大模型") }
            }

            Card(title: "文字清洗") {
                Row(label: "合并断行", symbol: "arrow.turn.down.left") { Value("开") }
                Row(label: "拼回断词", symbol: "textformat.abc") { Value("错误率 0.59%") }
                Row(label: "统一特殊字符", symbol: "textformat") { Value("开") }
                Row(label: "去掉引用编号", symbol: "number", divider: false) { Value(stripCitations ? "开" : "关") }
            }

            Card(title: "试一试") {
                TextEditor(text: $sample)
                    .font(.system(size: 12.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(height: 92)
                    .padding(.vertical, 8)
                Divider()
                let a = Engine.shared.analyze(sample)
                Row(label: "识别为") { Text(kindText(a)).foregroundStyle(RemTheme.accent).fontWeight(.medium) }
                VStack(alignment: .leading, spacing: 4) {
                    Text("发给大模型").font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(a.forModel).textSelection(.enabled)
                }
                .padding(.vertical, 10)
            }

            Card(title: "运行状态") {
                Row(label: "内存") { Value(String(format: "%.0f MB", memory)) }
                Row(label: "词典") { Value("\(Engine.shared.dict?.count ?? 0) 条") }
                Row(label: "例句") { Value("\(Engine.shared.examples?.count ?? 0) 个词条") }
                Row(label: "辅助功能权限") { Value(AXIsProcessTrusted() ? "已授权" : "未授权") }
                Row(label: "PDF 引擎", divider: false) { Value(PDFTranslator.enginePython() == nil ? "未安装" : "已安装") }
            }

            Card(title: "数据来源") {
                Row(label: "ECDICT 词典 · MIT") { Link("主页", destination: URL(string: "https://github.com/skywind3000/ECDICT")!) }
                Row(label: "Tatoeba 例句 · CC BY 2.0") { Link("主页", destination: URL(string: "https://tatoeba.org")!) }
                Row(label: "BabelDOC PDF 引擎", divider: false) {
                    Link("主页", destination: URL(string: "https://github.com/PDFMathTranslate/PDFMathTranslate-next")!)
                }
            }

            Card(title: "调试") {
                Row(label: "耗时日志") { Toggle("", isOn: $debugLog).labelsHidden().toggleStyle(.switch) }
                Row(label: "日志文件", divider: false) {
                    Button("打开") {
                        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Rem.log"))
                    }
                }
            }
        }
        .onAppear { memory = memoryFootprintMB() }
    }

    private func kindText(_ a: Analysis) -> String {
        switch a.kind {
        case .word(let w):
            if a.dictionaryHit { return "单词「\(w)」· 本地词典" + (singleWords ? " + 大模型" : "") }
            return "单词「\(w)」· 大模型"
        case .phrase(let w): return "短语「\(w)」· " + (a.dictionaryHit ? "词典 + 大模型" : "大模型")
        case .text: return "句子 · 大模型"
        }
    }
}
