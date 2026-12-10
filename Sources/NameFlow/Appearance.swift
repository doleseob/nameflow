import AppKit
import CoreText
import SwiftUI
import RenameCore

func A(_ key: String) -> String {
    guard let path = Bundle.module.path(forResource: "ko", ofType: "lproj"), let bundle = Bundle(path: path) else { return key }
    return bundle.localizedString(forKey: key, value: key, table: "Appearance")
}

enum AppTheme: String, CaseIterable, Identifiable {
    case pearl, paper, sage, midnight, graphite
    var id: String { rawValue }
    var isDark: Bool { self == .midnight || self == .graphite }
    var colorScheme: ColorScheme { isDark ? .dark : .light }
    var title: String { A("theme." + rawValue) }
    var detail: String { A("theme." + rawValue + ".detail") }
    var canvas: NSColor {
        switch self {
        case .pearl: NSColor(hex: 0xFBFCFD)
        case .paper: NSColor(hex: 0xFFFCF6)
        case .sage: NSColor(hex: 0xFAFCF9)
        case .midnight: NSColor(hex: 0x17222D)
        case .graphite: NSColor(hex: 0x242427)
        }
    }
    var sidebar: NSColor {
        switch self {
        case .pearl: NSColor(hex: 0xEFF2F5)
        case .paper: NSColor(hex: 0xF2ECE1)
        case .sage: NSColor(hex: 0xEAF0E8)
        case .midnight: NSColor(hex: 0x111B25)
        case .graphite: NSColor(hex: 0x1A1A1D)
        }
    }
    var text: NSColor { isDark ? NSColor(hex: 0xF0F2F4) : NSColor(hex: 0x202832) }
    var secondaryText: NSColor { isDark ? NSColor(hex: 0xB7C1CC) : NSColor(hex: 0x536170) }
    var accent: NSColor {
        switch self {
        case .pearl: NSColor(hex: 0x006D77)
        case .paper: NSColor(hex: 0x80603B)
        case .sage: NSColor(hex: 0x3D6852)
        case .midnight: NSColor(hex: 0x67C4CC)
        case .graphite: NSColor(hex: 0xB8ADE8)
        }
    }
    /// The primary save keeps a dark enough fill for its white label in every theme.
    var selectionBackground: NSColor {
        switch self {
        case .pearl: NSColor(hex: 0xDAEAF0)
        case .paper: NSColor(hex: 0xEEE1CC)
        case .sage: NSColor(hex: 0xDCE9DE)
        case .midnight: NSColor(hex: 0x334853)
        case .graphite: NSColor(hex: 0x494351)
        }
    }
    var selectionText: NSColor { text }
    var insertionHighlight: NSColor {
        switch self {
        case .pearl: NSColor(hex: 0xE0ECE5)
        case .paper: NSColor(hex: 0xE8E5CF)
        case .sage: NSColor(hex: 0xD4E7DD)
        case .midnight: NSColor(hex: 0x294A48)
        case .graphite: NSColor(hex: 0x414A45)
        }
    }
    var insertionText: NSColor { text }
    var saveAccent: NSColor { isDark ? NSColor(hex: 0x13727B) : accent }
}
private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

@MainActor
final class AppAppearance: ObservableObject {
    @Published var theme: AppTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "appearance.theme"); applyNativeAppearance() }
    }
    init() {
        theme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "appearance.theme") ?? "") ?? .pearl
        applyNativeAppearance()
    }
    private func applyNativeAppearance() { NSApplication.shared.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua) }
}

enum AppVersion {
    static var number: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    static var label: String { "v" + number }
}

enum AppTypography {
    private static let faces = ["Regular", "Medium", "SemiBold", "Bold"]
    static func registerFonts() {
        for face in faces {
            if let url = Bundle.module.url(forResource: "IBMPlexSans-" + face, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }
    static func nsFont(size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSFont {
        let name = weight >= .bold ? "IBMPlexSans-Bold" : weight >= .semibold ? "IBMPlexSans-SmBld" : weight >= .medium ? "IBMPlexSans-Medm" : "IBMPlexSans"
        let base = NSFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight)
        // Native cascade preserves complete Korean/Japanese glyphs without substituting boxes.
        let fallbacks = ["AppleSDGothicNeo-Regular", "HiraginoSans-W3"].map { NSFontDescriptor(name: $0, size: size) }
        let descriptor = base.fontDescriptor.addingAttributes([.cascadeList: fallbacks])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
    static func font(size: CGFloat = 13, weight: NSFont.Weight = .regular) -> Font { Font(nsFont(size: size, weight: weight)) }
}

struct AppearanceSettings: View {
    @EnvironmentObject private var appearance: AppAppearance
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                Text(A("Appearance")).font(AppTypography.font(size: 22, weight: .semibold))
                Spacer()
                Text("nameflow " + AppVersion.label).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
            }
            Text(A("Choose a theme. Your choice is saved on this Mac.")).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(AppTheme.allCases) { theme in
                    Button { appearance.theme = theme } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 0) {
                                Rectangle().fill(Color(nsColor: theme.sidebar)).frame(width: 34)
                                VStack(alignment: .leading, spacing: 6) {
                                    RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: theme.text)).frame(width: 80, height: 5)
                                    RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: theme.secondaryText).opacity(0.7)).frame(width: 110, height: 4)
                                    RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: theme.saveAccent)).frame(width: 48, height: 12)
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color(nsColor: theme.canvas))
                            }.frame(height: 70).clipShape(RoundedRectangle(cornerRadius: 6))
                            HStack {
                                Text(theme.title).font(AppTypography.font(weight: .medium))
                                Spacer()
                                if appearance.theme == theme { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: appearance.theme.accent)) }
                            }
                            Text(theme.detail).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
                        }.padding(12).background(Color(nsColor: appearance.theme.canvas), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel(theme.title + ". " + theme.detail).accessibilityAddTraits(appearance.theme == theme ? .isSelected : [])
                }
            }
            Divider()
            HStack {
                Text(A("Typography") + ": IBM Plex Sans").font(AppTypography.font(size: 12))
                Spacer()
                Button(A("Font license")) {
                    if let url = Bundle.module.url(forResource: "IBM-Plex-OFL", withExtension: "txt") { NSWorkspace.shared.open(url) }
                }
            }
            HStack {
                Spacer()
                Button(U("Close Settings")) { NSApp.keyWindow?.close() }
                    .keyboardShortcut("w", modifiers: .command)
            }
            Text(A("Korean and Japanese use macOS font fallback when needed.")).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
        }.padding(26).frame(width: 540)
            .font(AppTypography.font()).foregroundStyle(Color(nsColor: appearance.theme.text))
            .background(Color(nsColor: appearance.theme.sidebar))
            .preferredColorScheme(appearance.theme.colorScheme)
    }
}

@MainActor
func showNameflowAbout() {
    NSApp.orderFrontStandardAboutPanel(options: [
        .applicationName: "nameflow",
        .applicationVersion: AppVersion.number,
        .version: AppVersion.build,
        .credits: NSAttributedString(string: "by.doleseob with ChatGPT\n\n" + A("Font: IBM Plex Sans · SIL Open Font License 1.1"), attributes: [.font: AppTypography.nsFont(size: 12)])
    ])
}


// Keep the shortcut local to the settings window so the workspace stays open.
struct SettingsCloseShortcut: NSViewRepresentable {
    func makeNSView(context: Context) -> SettingsShortcutView { SettingsShortcutView() }
    func updateNSView(_ view: SettingsShortcutView, context: Context) {}
    static func dismantleNSView(_ view: SettingsShortcutView, coordinator: ()) { view.stop() }
}

final class SettingsShortcutView: NSView {
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let window = self?.window, NSApp.keyWindow === window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "w" else { return event }
            window.close()
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
