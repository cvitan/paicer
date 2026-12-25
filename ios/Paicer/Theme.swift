import SwiftUI

/// The colors of `docs/brand`, light and dark.
extension Color {
    static let page = Color(light: 0xFAF8F2, dark: 0x151616)
    static let card = Color(light: 0xFFFFFF, dark: 0x242525)
    static let raised = Color(light: 0xEFEAE1, dark: 0x2B2C2C)
    static let ink = Color(light: 0x18272E, dark: 0xF4EEDF)
    static let muted = Color(light: 0x586268, dark: 0xBAB6AC)
    /// What can be tapped or is selected, and today.
    static let accent = Color(light: 0xA33F18, dark: 0xDE7848)
    /// The logo's orange, for outlines and lines. Too light for small text.
    static let brand = Color(light: 0xC95829, dark: 0xDE7848)
    /// Workout data, such as a pace, and Coach.
    static let data = Color(light: 0x245D76, dark: 0xABD9EB)
    /// A soft orange next to the other two, for pictures only.
    static let sand = Color(light: 0xD9A98F, dark: 0x8A523A)
    static let mainButton = Color(light: 0xA33F18, dark: 0xDE7848)
    static let onMainButton = Color(light: 0xFFFFFF, dark: 0x151616)
    static let outline = Color.ink.opacity(0.35)
    static let divider = Color.ink.opacity(0.15)

    private init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
    }
}

private extension UIColor {
    convenience init(_ hex: UInt32) {
        let part = { (shift: UInt32) in CGFloat(hex >> shift & 0xFF) / 255 }
        self.init(red: part(16), green: part(8), blue: part(0), alpha: 1)
    }
}

extension View {
    func card(
        _ background: Color = .card, outlined: Bool = false, in line: Color = .brand,
        subtleBorder: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        return padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: shape)
            .overlay {
                if outlined { shape.strokeBorder(line, lineWidth: 1.5) }
                else if subtleBorder { shape.strokeBorder(Color.divider, lineWidth: 1) }
            }
            .contentShape(shape)
    }
}

struct MainButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        WideLabel(configuration: configuration)
            .foregroundStyle(Color.onMainButton)
            .background(Color.mainButton, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct OutlinedButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        WideLabel(configuration: configuration)
            .foregroundStyle(Color.ink)
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.outline) }
    }
}

/// The button OpenAI asks for: black, or white in the dark, with its logo.
struct ContinueWithChatGPT: View {
    var title = "Continue with ChatGPT"
    let isBusy: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let isDark = scheme == .dark
        Button(action: action) {
            HStack(spacing: 10) {
                // The logo has the opposite color of the page, and of the button here.
                Image("ChatGPT").renderingMode(.template).accessibilityHidden(true)
                Text(isBusy ? "Opening ChatGPT…" : title)
            }
        }
        .buttonStyle(Style(ink: isDark ? .black : .white, page: isDark ? .white : .black))
        .disabled(isBusy)
    }

    private struct Style: ButtonStyle {
        let ink, page: Color
        func makeBody(configuration: Configuration) -> some View {
            WideLabel(configuration: configuration)
                .foregroundStyle(ink)
                .background(page, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct WideLabel: View {
    let configuration: ButtonStyleConfiguration

    var body: some View {
        configuration.label
            .fontWeight(.semibold)
            .multilineTextAlignment(.center)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A scrolling page of cards.
struct Page<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .background(Color.page)
        .foregroundStyle(Color.ink)
    }
}

extension View {
    /// Sets what belongs together apart, behind a line.
    func indented() -> some View {
        padding(.leading, 14)
            .overlay(alignment: .leading) { Capsule().fill(Color.brand).frame(width: 3) }
    }
}

/// A title with a smaller line below it.
struct TitleAndDetail: View {
    let title, detail: String
    var detailLines: Int?
    /// Blue is for what to do in a workout. Everything else is gray.
    var isData = false
    var isOptional = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if isOptional {
                // Beside the title, or below one that needs the whole width.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { Text(title); OptionalLabel() }
                    VStack(alignment: .leading, spacing: 3) { Text(title); OptionalLabel() }
                }
            } else {
                Text(title)
            }
            if !detail.isEmpty {
                Text(detail).font(.subheadline).monospacedDigit()
                    .foregroundStyle(isData ? Color.data : Color.muted)
                    .lineLimit(detailLines)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// Marks a workout the athlete can leave out.
struct OptionalLabel: View {
    var body: some View {
        Text("Optional")
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.muted)
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2)
            .overlay { Capsule().strokeBorder(Color.muted.opacity(0.5)) }
    }
}

/// A row that leads somewhere else.
struct LinkRow: View {
    let title, detail: String
    var outlined = false
    var subtleBorder = false

    var body: some View {
        HStack {
            TitleAndDetail(title: title, detail: detail)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .foregroundStyle(Color.muted)
                .accessibilityHidden(true)
        }
        .card(outlined: outlined, subtleBorder: subtleBorder)
    }
}
