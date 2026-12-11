import Foundation

/// Renders README markdown. A parse failure falls back to the plain text, so
/// a malformed README never leaves an empty pane.
enum StoreMarkdown {
    static func rendered(_ text: String) -> AttributedString {
        rendered(text) { markdown in
            try AttributedString(
                markdown: markdown,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
            )
        }
    }

    static func rendered(
        _ text: String,
        parse: (String) throws -> AttributedString
    ) -> AttributedString {
        (try? parse(text)) ?? AttributedString(text)
    }
}
