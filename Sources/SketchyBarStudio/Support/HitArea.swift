import SwiftUI

extension View {
    /// Fixed 28x28 hit area. Shared by the small icon buttons that
    /// otherwise miss the minimum hit size.
    func hitArea() -> some View {
        frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }
}
