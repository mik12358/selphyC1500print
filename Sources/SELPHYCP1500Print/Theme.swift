import AppKit
import SwiftUI

/// The interface theme. `neutralGrey` follows darktable's "elegant grey" theme (darktable 5.6,
/// data/themes/darktable-elegant-grey.css and darktable.css): mid-grey panels with light text and
/// a middle grey behind the image, so that the eye adapts to a neutral surround (L* 50) and the
/// colours and brightness of the photo are judged without the bias of a white or black frame.
enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    /// The default: the photos are judged against a neutral surround.
    case neutralGrey, light, dark

    var id: String { rawValue }

    /// The theme a stored value names; the retired "system" (and anything unknown) is the default.
    init(stored: String?) {
        self = stored.flatMap(AppTheme.init(rawValue:)) ?? .neutralGrey
    }

    var title: String {
        switch self {
        case .neutralGrey: tr("Neutral grey (for judging colours)")
        case .light: tr("Light")
        case .dark: tr("Dark")
        }
    }

    var explanation: String {
        switch self {
        case .neutralGrey:
            tr("Mid-grey interface with a middle grey (L* 50) around the photo, as in darktable's grey theme: a neutral surround makes colours and brightness easier to judge. Controls are grey too, without the accent colour.")
        default:
            tr("The preview keeps a middle grey around the photo, but the light or dark window around it still affects how its colours look: for judging them, the neutral grey theme or the full-screen view is more reliable.")
        }
    }

    /// The AppKit appearance of the whole app (windows, dialogs, print and save panels). The grey
    /// theme has light text, so it is built on the dark appearance.
    var appearanceName: NSAppearance.Name {
        switch self {
        case .light: .aqua
        case .dark, .neutralGrey: .darkAqua
        }
    }

    var palette: ThemePalette {
        switch self {
        case .neutralGrey: .neutralGrey
        case .light, .dark: .standard
        }
    }

    @MainActor
    static func apply(_ theme: AppTheme) {
        NSApp.appearance = NSAppearance(named: theme.appearanceName)
    }
}

/// The colours the app paints itself (everything else comes from the system appearance).
struct ThemePalette: Sendable {
    /// Window and panes.
    var windowBackground: Color
    /// The photo list.
    var panelBackground: Color
    /// Behind the photo in the preview.
    var imageSurround: Color
    /// Selected row in the photo list.
    var selection: Color
    /// Outline of the drop target.
    var highlight: Color
    /// Tint of the controls; nil = the system accent colour.
    var tint: Color?
    /// Whether the app paints its own backgrounds over the system ones (forms, toolbar).
    var paintsBackgrounds: Bool
    /// Cards and banners on the window background.
    var cardBackground: Color
    /// Hairlines around cards.
    var separator: Color

    /// The light and dark themes: the system's own colours for the chosen appearance.
    static let standard = ThemePalette(
        windowBackground: Color(nsColor: .windowBackgroundColor),
        panelBackground: Color(nsColor: .controlBackgroundColor),
        imageSurround: Color(nsColor: .windowBackgroundColor),
        selection: Color.accentColor.opacity(0.18),
        highlight: Color.accentColor,
        tint: nil,
        paintsBackgrounds: false,
        cardBackground: Color(nsColor: .controlBackgroundColor),
        separator: Color(nsColor: .separatorColor)
    )

    /// darktable's grey scale (darktable.css): grey_NN in sRGB.
    static func darktableGrey(_ value: Int) -> Color {
        let v = Double(value) / 255
        return Color(.sRGB, red: v, green: v, blue: v, opacity: 1)
    }

    /// darktable's middle grey (grey_50, L* 50): behind the photo in the preview (in every theme
    /// unless switched off) and in the full-screen view.
    static let middleGrey = darktableGrey(0x77)

    static let neutralGrey = ThemePalette(
        windowBackground: darktableGrey(0x6A),   // grey_45: bg_color, the general background
        panelBackground: darktableGrey(0x6A),    // grey_45
        imageSurround: middleGrey,               // grey_50: darkroom_bg_color, "middle grey"
        selection: darktableGrey(0x84),          // grey_55: selected_bg_color
        highlight: darktableGrey(0xF1),          // grey_95: fg_color
        tint: darktableGrey(0x3B),               // grey_25: neutral, keeps white text readable
        paintsBackgrounds: true,
        cardBackground: darktableGrey(0x72),     // between bg_color and the middle grey
        separator: darktableGrey(0x5A)
    )
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = ThemePalette.neutralGrey
}

extension EnvironmentValues {
    /// The palette of the current theme (set by the window roots).
    var palette: ThemePalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension View {
    /// Palette and control tint of `theme`, for a window's root view. The toolbar keeps the
    /// system's own look over the window's colour: an opaque toolbar background took the sidebar
    /// out of its floating column, and its content ran under the window's edge.
    func themed(_ theme: AppTheme) -> some View {
        let palette = theme.palette
        return self
            .environment(\.palette, palette)
            .tint(palette.tint)
    }
}
