import SwiftUI

struct CodePreviewView: View {
    let file: ConfigFile
    let contents: String
    let selectedLine: Int?
    let highlightedLines: Set<Int>
    let theme: AppTheme
    @State private var lines: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Code", systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.headline)

                Spacer()

                Text(file.kind.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Divider()

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(lines.indices, id: \.self) { index in
                            CodeLineView(
                                number: index + 1,
                                text: lines[index],
                                isSelected: selectedLine == index + 1,
                                isChanged: highlightedLines.contains(index + 1),
                                theme: theme,
                                language: language
                            )
                            .id(index)
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: selectedLine) { _, line in
                    guard let line else { return }
                    proxy.scrollTo(line - 1, anchor: .center)
                }
                .onAppear {
                    guard let line = selectedLine else { return }
                    proxy.scrollTo(line - 1, anchor: .center)
                }
            }
        }
        .background(theme.background.opacity(0.45))
        .onAppear(perform: loadLines)
        .onChange(of: file.id) { _, _ in loadLines() }
        .onChange(of: contents) { _, _ in loadLines() }
    }

    private var language: SourceLanguage {
        SourceSyntaxHighlighter.language(for: file.url, contents: contents)
    }

    private func loadLines() {
        lines = contents.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }
}

private struct CodeLineView: View {
    let number: Int
    let text: String
    let isSelected: Bool
    let isChanged: Bool
    let theme: AppTheme
    let language: SourceLanguage

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(.caption, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
                .padding(.top, 2)

            HighlightedCodeText(text: displayText, language: language, theme: theme)
                .font(.system(.body, design: .monospaced))
                .lineSpacing(3)
                .textSelection(.enabled)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 6))
    }

    private var displayText: String {
        text.isEmpty ? " " : text
    }

    private var verticalPadding: CGFloat {
        text.count > 96 ? 7 : 5
    }

    private var background: Color {
        if isSelected {
            return theme.accent.opacity(0.24)
        } else if isChanged {
            return Color.warningOrange.opacity(0.16)
        } else {
            return Color.clear
        }
    }
}

private struct HighlightedCodeText: View {
    let text: String
    let language: SourceLanguage
    let theme: AppTheme

    var body: some View {
        rendered
    }

    private var rendered: Text {
        let source = text as NSString
        return SourceSyntaxHighlighter.tokens(in: text, language: language).reduce(Text("")) { partial, token in
            partial + Text(source.substring(with: token.range)).foregroundColor(token.kind.color(in: theme))
        }
    }
}
