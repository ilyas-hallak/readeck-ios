import SwiftUI

struct AnnotationColorPicker: View {
    /// The highlight's color on the server. No color is marked when the app does not know it.
    let selectedColor: String
    let onColorSelected: (AnnotationColor) -> Void

    var body: some View {
        HStack(spacing: 16) {
            ForEach(Constants.annotationColors, id: \.self) { color in
                ColorButton(
                    color: color,
                    isSelected: color.rawValue == selectedColor,
                    onTap: onColorSelected
                )
            }
        }
    }
}

private struct ColorButton: View {
    let color: AnnotationColor
    let isSelected: Bool
    let onTap: (AnnotationColor) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: { onTap(color) }) {
            Circle()
                .fill(color.swiftUIColor(isDark: colorScheme == .dark))
                .frame(width: 44, height: 44)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            // Fixed like the circle, so it does not outgrow it.
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(color.localizedName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(AccessibilityID.HighlightEditor.color(color))
    }
}

#Preview {
    AnnotationColorPicker(selectedColor: "green") { _ in }
        .padding()
}
