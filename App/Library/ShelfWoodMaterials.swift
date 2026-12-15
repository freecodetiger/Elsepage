import SwiftUI

/// Backdrop and optical depth-of-field scrim tokens shared by `LibraryView`
/// and `FocusedBookOverlay` over the RealityKit 3D mahogany bookcase.
enum ShelfWoodPalette {
    /// Deep mahogany wall backdrop matching the 3D cabinet seamlessly before ARView's first frame.
    static func bookcaseWall(dark: Bool) -> Color {
        dark
            ? Color(red: 0.08, green: 0.04, blue: 0.03)
            : Color(red: 0.13, green: 0.06, blue: 0.04)
    }

    /// Optical depth-of-field scrim layered behind the pulled-out focused book cover.
    static func focusScrim(dark: Bool) -> Color {
        dark
            ? Color.black.opacity(0.46)
            : Color(red: 0.965, green: 0.961, blue: 0.949).opacity(0.36)
    }
}
