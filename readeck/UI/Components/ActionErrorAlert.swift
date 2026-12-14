import SwiftUI

/// Shows a failed change as an alert and clears the message once it is dismissed.
private struct ActionErrorAlert: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .alert("Error".localized, isPresented: isPresented, presenting: message) { _ in
                Button("OK".localized, role: .cancel) {}
            } message: { message in
                Text(message)
            }
    }

    private var isPresented: Binding<Bool> {
        Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )
    }
}

extension View {
    func actionErrorAlert(_ message: Binding<String?>) -> some View {
        modifier(ActionErrorAlert(message: message))
    }
}
