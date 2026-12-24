import SwiftUI

extension Color {
    static let page = Color(hex: 0x0a111e)
    static let card = Color(hex: 0x111b2c)
    static let raised = Color(hex: 0x1b2940)
    static let ink = Color(hex: 0xeef3fb)
    static let muted = Color(hex: 0x9fb0c9)
    /// For outlines and icons. Too light to put white text on.
    static let accent = Color(hex: 0xff6b57)

    /// Dark enough for white text.
    static let mainButton = Color(hex: 0xd6402b)
    static let outline = Color(hex: 0x3a4d6d)

    private init(hex: UInt32) {
        let part = { (shift: UInt32) in Double(hex >> shift & 0xff) / 255 }
        self.init(red: part(16), green: part(8), blue: part(0))
    }
}

extension View {
    func card(_ background: Color = .card, outlined: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        return padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: shape)
            .overlay { if outlined { shape.strokeBorder(Color.accent) } }
            .contentShape(shape)
    }
}

struct MainButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        WideLabel(configuration: configuration)
            .foregroundStyle(.white)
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

/// A title with a smaller line below it.
struct TitleAndDetail: View {
    let title, detail: String
    var detailLines: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            if !detail.isEmpty {
                Text(inline(detail)).font(.subheadline).foregroundStyle(Color.muted)
                    .lineLimit(detailLines)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// A row that leads somewhere else.
struct LinkRow: View {
    let title, detail: String
    var outlined = false

    var body: some View {
        HStack {
            TitleAndDetail(title: title, detail: detail)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .foregroundStyle(Color.muted)
                .accessibilityHidden(true)
        }
        .card(outlined: outlined)
    }
}
