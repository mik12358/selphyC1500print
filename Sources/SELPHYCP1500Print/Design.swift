import SwiftUI

/// The spacing, sizes and small building blocks every window uses, so that they look like one
/// product: a 4-point spacing scale, one corner radius, one way of showing a status.
enum Design {
    /// Spacing scale (points).
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32

    static let corner: CGFloat = 8
    static let largeCorner: CGFloat = 12

    /// Column widths of the main window.
    /// The sidebar never narrower than its ideal width: squeezed under it, the list's content ran
    /// past the column's leading edge. It can be widened up to 520 points (long album titles, 1.3).
    static let sidebarWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (220, 220, 520)
    static let inspectorWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (260, 280, 400)
    static let thumbnail: CGFloat = 44
}

/// How a message is meant: it decides its symbol and colour.
enum MessageKind: Equatable, Sendable {
    case info, progress, success, warning, error

    var symbol: String {
        switch self {
        case .info: "info.circle"
        case .progress: "clock"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .info, .progress: .secondary
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }
}

/// A one-line status with its symbol, as used in the footers of the windows.
struct StatusLine: View {
    let text: String
    let kind: MessageKind

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.s) {
            if kind == .progress {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                Image(systemName: kind.symbol)
                    .foregroundStyle(kind.color)
                    .accessibilityHidden(true)
            }
            Text(text)
                .foregroundStyle(kind == .info ? .secondary : .primary)
                .lineLimit(2)
                .truncationMode(.tail)
                // The whole text, when the two lines cut it.
                .help(text)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A rounded panel on the window background (cards of the welcome screen, banners).
struct Card<Content: View>: View {
    @Environment(\.palette) private var palette
    var padding: CGFloat = Design.l
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: Design.largeCorner))
            .overlay(RoundedRectangle(cornerRadius: Design.largeCorner).strokeBorder(palette.separator, lineWidth: 0.5))
    }
}

/// The section titles of the inspector and of the settings.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}
