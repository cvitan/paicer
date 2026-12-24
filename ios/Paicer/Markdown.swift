import SwiftUI

/// One piece of a plan's text. Paicer's plans use few kinds, and anything else
/// is shown as a paragraph, so no text ever disappears.
enum Block: Equatable {
    case heading(String), paragraph(String), item(marker: String, text: String), table([[String]])
}

/// With `keepsLineBreaks`, every line is its own paragraph.
func blocks(_ markdown: String, keepsLineBreaks: Bool = false) -> [Block] {
    var out: [Block] = []
    var joins = false  // whether a plain line continues the last block

    for line in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
        let line = line.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || (line.count >= 3 && line.allSatisfy { $0 == "-" }) {
            joins = false
        } else if line.hasPrefix("|") {
            var cells = cells(line)
            if cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) { cells = [] }
            if joins, case .table(let rows) = out.last {
                out[out.count - 1] = .table(cells.isEmpty ? rows : rows + [cells])
            } else if !cells.isEmpty {
                out.append(.table([cells]))
            }
            joins = true
        } else if let match = line.firstMatch(of: /^#{1,6}\s+(.+)$/) {
            out.append(.heading(String(match.1)))
            joins = false
        } else if let match = line.firstMatch(of: /^(?:[-*+]|(\d{1,3}[.)]))\s+(.+)$/) {
            out.append(.item(marker: match.1.map(String.init) ?? "•", text: String(match.2)))
            joins = !keepsLineBreaks
        } else if joins, case .paragraph(let text) = out.last {
            out[out.count - 1] = .paragraph(text + " " + line)
        } else if joins, case .item(let marker, let text) = out.last {
            out[out.count - 1] = .item(marker: marker, text: text + " " + line)
        } else {
            out.append(.paragraph(line))
            joins = !keepsLineBreaks
        }
    }
    return out
}

private func cells(_ line: String) -> [String] {
    // "\|" is a bar inside a cell. No plan holds a null character to clash with.
    var inner = line.dropFirst().replacingOccurrences(of: "\\|", with: "\0")
    if inner.hasSuffix("|") { inner.removeLast() }
    return inner.split(separator: "|", omittingEmptySubsequences: false).map {
        $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\0", with: "|")
    }
}

/// Bold text, links and the like within one block.
func inline(_ markdown: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: keepingSigns(markdown), options: options))
        ?? AttributedString(markdown)
}

/// Markdown would take the signs out of `3*8, 3*10` and `1~2, 3~4`, and leave
/// other numbers behind. Between letters or digits they are never formatting here.
private func keepingSigns(_ markdown: String) -> String {
    let letters = Array(markdown)
    var out = ""
    for (index, letter) in letters.enumerated() {
        if letter == "*" || letter == "~", index > 0, index + 1 < letters.count {
            let around = [letters[index - 1], letters[index + 1]]
            if around.allSatisfy({ $0.isLetter || $0.isNumber }), around.contains(where: \.isNumber) {
                out.append("\\")
            }
        }
        out.append(letter)
    }
    return out
}

struct MarkdownView: View {
    private let shown: [Block]

    init(_ markdown: String, keepsLineBreaks: Bool = false) {
        shown = blocks(markdown, keepsLineBreaks: keepsLineBreaks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(shown.indices, id: \.self) { index in
                switch shown[index] {
                case .heading(let text):
                    Text(inline(text)).font(.headline).accessibilityAddTraits(.isHeader)
                case .paragraph(let text):
                    Text(inline(text))
                case .item(let marker, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(marker)
                        Text(inline(text))
                    }
                    .accessibilityElement(children: .combine)
                case .table(let rows):
                    TableView(rows: rows)
                }
            }
        }
        .multilineTextAlignment(.leading)
    }
}

private struct TableView: View {
    let rows: [[String]]
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize {
            // Columns would leave room for a few letters each.
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows.indices, id: \.self) { row in
                    Text(inline(rows[row].filter { !$0.isEmpty }.joined(separator: " · ")))
                        .fontWeight(row == 0 ? .semibold : nil)
                }
            }
        } else {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            Text(inline(rows[row][column]))
                                .fontWeight(row == 0 ? .semibold : nil)
                        }
                    }
                    if row == 0 { Divider() }
                }
            }
            .font(.subheadline)
        }
    }
}
