import SwiftUI

/// The scanner settings the user noted beside a scanner profile (Settings > Colour), shown wherever a
/// scan is asked for: the profile holds only for scans made with them.
struct ScannerNotes: View {
    @Environment(AppSettings.self) private var settings
    /// The file name of the profile; "" when the one embedded in the scans is used.
    let profile: String

    var body: some View {
        let notes = settings.scannerNotes(for: profile).trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: Design.xs) {
            if notes.isEmpty {
                Text(tr("Note the settings of your scanner in Settings > Colour: they will be shown here before every scan."))
                    .foregroundStyle(.secondary)
            } else {
                Text(tr("Your scanner settings for this profile")).fontWeight(.semibold)
                Text(notes).textSelection(.enabled)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .padding(notes.isEmpty ? 0 : Design.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(notes.isEmpty ? Color.clear : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }
}
