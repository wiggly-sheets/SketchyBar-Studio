import AppKit
import SwiftUI

extension View {
    /// Resigns first responder after appearing when a text field grabbed it.
    /// SwiftUI's noInitialFocus modifier is unavailable for the macOS target
    /// in this SDK, so opening a pane or sheet must not show a focus ring
    /// with selected text in its first text field.
    func noInitialTextFocus() -> some View {
        onAppear {
            DispatchQueue.main.async {
                guard let window = NSApp.keyWindow,
                      window.firstResponder is NSTextView else { return }
                window.makeFirstResponder(nil)
            }
        }
    }
}
