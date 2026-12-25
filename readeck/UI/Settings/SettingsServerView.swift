//
//  SettingsServerView.swift
//  readeck
//
//  Created by Ilyas Hallak on 29.06.25.
//

import SwiftUI

struct SettingsServerView: View {
    @State private var viewModel = SettingsServerViewModel()

    var body: some View {
        Section {
            SettingsRowValue(
                icon: "server.rack",
                title: "Server",
                value: viewModel.endpoint.isEmpty ? "Not set" : viewModel.endpoint
            )

            SettingsRowValue(
                icon: "person.circle.fill",
                title: "Username".localized,
                value: viewModel.username.isEmpty ? "Not set" : viewModel.username
            )

            if !viewModel.customHeaders.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    // Main row with icon and title
                    HStack(spacing: 12) {
                        Image(systemName: "list.bullet.rectangle")
                            .foregroundColor(.accentColor)
                            .frame(width: 24)
                        Text("Custom Headers")
                            .foregroundColor(.primary)
                        Spacer()
                    }

                    // List of headers in small text
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(viewModel.customHeaders.keys.sorted()), id: \.self) { key in
                            Text("\(key): \(viewModel.customHeaders[key] ?? "")")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.leading, 36) // Align with title text
                        }
                    }
                }
                .padding(.vertical, 8)
            }

            SettingsRowButton(
                icon: "rectangle.portrait.and.arrow.right",
                iconColor: .red,
                title: "Logout".localized,
                subtitle: logoutProgress,
                destructive: true
            ) {
                Task { await viewModel.prepareLogout() }
            }
            .disabled(viewModel.logoutStep != nil)
        } header: {
            Text("Server Connection")
        } footer: {
            Text("Your current server connection and login credentials.")
        }
        .alert("Logout", isPresented: $viewModel.isConfirmingLogout) {
            Button("Cancel", role: .cancel) { }
            Button(viewModel.unsentChangesCount > 0 ? "Log Out Anyway" : "Logout", role: .destructive) {
                Task {
                    await viewModel.logout()
                }
            }
        } message: {
            Text(logoutMessage)
        }
        .actionErrorAlert($viewModel.errorMessage)
        .task {
            await viewModel.loadServerSettings()
        }
    }

    private var logoutProgress: String? {
        switch viewModel.logoutStep {
        case .sendingChanges: "Sending changes...".localized
        case .loggingOut: "Logging out...".localized
        case nil: nil
        }
    }

    private var logoutMessage: LocalizedStringKey {
        switch viewModel.unsentChangesCount {
        case 0: "Are you sure you want to log out? This removes your login and all saved articles from this device."
        case 1: "1 change could not be sent to the server. It will be lost if you log out."
        default: "\(viewModel.unsentChangesCount) changes could not be sent to the server. They will be lost if you log out."
        }
    }
}

#Preview {
    List {
        SettingsServerView()
    }
    .listStyle(.insetGrouped)
}
