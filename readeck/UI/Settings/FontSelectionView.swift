//
//  FontSelectionView.swift
//  readeck
//
//  Created by Ilyas Hallak on 08.11.25.
//

import SwiftUI

struct FontSelectionView: View {
    @State private var viewModel: FontSettingsViewModel
    @State private var showCSSHelp = false
    @State private var isPreviewExpanded = false
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var appSettings

    @AppStorage(ArticleReaderAvailability.preferenceKey)
    private var useNativeWebView = ArticleReaderAvailability.prefersNativeReaderByDefault

    init(viewModel: FontSettingsViewModel = FontSettingsViewModel()) {
        self.viewModel = viewModel
    }

    var body: some View {
        List {
            articleReaderSection
            fontSection
            colorThemeSection
            readerLayoutSection
            visibilitySection
            customCSSSection
        }
        .listStyle(.insetGrouped)
        .oledScrollBackground(appSettings.theme.isOLED)
        .navigationTitle("Reader Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.loadFontSettings()
        }
        .sheet(isPresented: $showCSSHelp) {
            CustomCSSHelpView(customCSS: $viewModel.customCSS)
        }
    }

    // MARK: - Preview

    private var previewBackgroundColor: Color {
        viewModel.effectiveBackgroundColor ?? Color(.systemBackground)
    }

    private var previewTextColor: Color {
        viewModel.effectiveTextColor ?? .primary
    }

    private var previewSecondaryColor: Color {
        (viewModel.effectiveTextColor ?? .secondary).opacity(0.6)
    }

    private var readerPreview: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("The Future of Reading Apps")
                    .font(viewModel.previewTitleFont)
                    .fontWeight(.semibold)
                    .foregroundColor(previewTextColor)
                    .lineLimit(2)
                    .padding(.bottom, 4)

                HStack(spacing: 4) {
                    Image(systemName: "person")
                        .font(.caption)
                        .foregroundColor(previewSecondaryColor)
                    Text("Jane Doe · Mar 21, 2026")
                        .font(viewModel.previewCaptionFont)
                        .foregroundColor(previewSecondaryColor)
                }
                .padding(.bottom, 8)

                Text("Lorem ipsum dolor sit amet, consectetur adipiscing elit. Sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris.")
                    .font(viewModel.previewBodyFont)
                    .foregroundColor(previewTextColor)
                    .lineSpacing(viewModel.previewLineSpacing)
                    .lineLimit(5)
            }
            .padding(.horizontal, viewModel.horizontalMargin)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(previewBackgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 2)
    }

    // MARK: - Article Reader Section

    /// Only shown where the native reader can actually run, otherwise the toggle
    /// would have no effect (see ArticleReaderAvailability).
    @ViewBuilder
    private var articleReaderSection: some View {
        if ArticleReaderAvailability.isNativeReaderSupported {
            Section {
                Toggle("Modern Reader", isOn: $useNativeWebView)
                    .accessibilityIdentifier(AccessibilityID.ReaderSettings.modernReaderToggle)
                if #available(iOS 26.0, *), showsProgressStyle {
                    NavigationLink {
                        ReadingProgressStyleView(viewModel: viewModel)
                    } label: {
                        LabeledContent("Progress Style", value: progressStyleTitle)
                    }
                }
            } header: {
                Text("Reader")
            } footer: {
                Text("Uses the new reader built for iOS 26. Faster and better integrated. Switch it off if you run into display problems.")
            }
        }
    }

    private var showsProgressStyle: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return ArticleReaderAvailability.isNativeReaderSupported && useNativeWebView
    }

    private var progressStyleTitle: String {
        viewModel.hideProgressBar ? "Off".localized : viewModel.readingProgressStyle.localizedTitle
    }

    // MARK: - Font Section

    private var fontSection: some View {
        Section {
            // Not a DisclosureGroup, that one indents the preview against the other rows
            Button {
                withAnimation { isPreviewExpanded.toggle() }
            } label: {
                HStack {
                    Text("Preview")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isPreviewExpanded ? 180 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isPreviewExpanded {
                readerPreview
                    .padding(.vertical, 4)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }

            NavigationLink {
                FontFamilySelectionView(viewModel: viewModel, onSelect: revealPreview)
            } label: {
                LabeledContent("Font family", value: viewModel.selectedFontFamily.displayName)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Font size")

                // S / M / L / XL / Custom picker
                HStack(spacing: 8) {
                    ForEach(FontSize.allCases, id: \.self) { size in
                        Button(action: {
                            viewModel.selectedFontSize = size
                            if size != .custom {
                                viewModel.fontSizeNumeric = size.size
                            }
                            revealPreview()
                            Task { await viewModel.saveFontSettings() }
                        }) {
                            Text(size.displayName)
                                .font(.subheadline)
                                .fontWeight(viewModel.selectedFontSize == size ? .semibold : .regular)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(viewModel.selectedFontSize == size ? Color.accentColor : Color(.tertiarySystemFill))
                                )
                                .foregroundColor(viewModel.selectedFontSize == size ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Custom +/- controls
                if viewModel.selectedFontSize == .custom {
                    stepperRow(
                        value: $viewModel.fontSizeNumeric,
                        label: "\(Int(viewModel.fontSizeNumeric))px",
                        identifier: AccessibilityID.ReaderSettings.fontSize,
                        range: 10...30,
                        step: 1
                    ) {
                        revealPreview()
                        Task { await viewModel.saveFontSettings() }
                    }
                }
            }
        } header: {
            Text("Font")
        }
    }

    // Only user changes open the preview, loading the saved values must not
    private func revealPreview() {
        withAnimation { isPreviewExpanded = true }
    }

    // MARK: - Color Theme Section

    private var colorThemeSection: some View {
        Section {
            // Theme preset grid
            LazyVGrid(columns: [
                GridItem(.flexible()),
                GridItem(.flexible()),
                GridItem(.flexible()),
                GridItem(.flexible())
            ], spacing: 10) {
                ForEach(ReaderColorTheme.allCases, id: \.self) { theme in
                    colorThemeButton(theme)
                }
            }
            .padding(.vertical, 4)

            // Custom color pickers (only when custom is selected)
            if viewModel.readerColorTheme == .custom {
                ColorPicker("Background", selection: $viewModel.customBackgroundColor, supportsOpacity: false)
                    .onChange(of: viewModel.customBackgroundColor) {
                        Task { await viewModel.saveColorTheme() }
                    }
                ColorPicker("Text", selection: $viewModel.customTextColor, supportsOpacity: false)
                    .onChange(of: viewModel.customTextColor) {
                        Task { await viewModel.saveColorTheme() }
                    }
            }
        } header: {
            Text("Color Theme")
        }
    }

    private func colorThemeButton(_ theme: ReaderColorTheme) -> some View {
        let isSelected = viewModel.readerColorTheme == theme
        let bgColor = theme.backgroundColor ?? Color(.systemBackground)
        let textColor = theme.textColor ?? .primary

        return Button(action: {
            viewModel.readerColorTheme = theme
            Task { await viewModel.saveColorTheme() }
        }) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme == .custom ? Color.clear : bgColor)
                    .overlay(
                        Group {
                            if theme == .custom {
                                LinearGradient(
                                    colors: [.red, .blue, .green, .yellow],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            } else {
                                Text("Aa")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(textColor)
                            }
                        }
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isSelected ? 2 : 1)
                    )
                    .frame(height: 40)

                Text(theme.displayName)
                    .font(.caption2)
                    .foregroundColor(isSelected ? .accentColor : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Reader Layout Section

    private var readerLayoutSection: some View {
        Section {
            HStack {
                Text("Horizontal margin")
                Spacer()
                stepperRow(
                    value: $viewModel.horizontalMargin,
                    label: "\(Int(viewModel.horizontalMargin))px",
                    identifier: AccessibilityID.ReaderSettings.horizontalMargin,
                    range: 0...40,
                    step: 1
                ) {
                    Task { await viewModel.saveReaderLayout() }
                }
            }

            HStack {
                Text("Line height")
                Spacer()
                stepperRow(
                    value: $viewModel.lineHeight,
                    label: String(format: "%.1f", viewModel.lineHeight),
                    identifier: AccessibilityID.ReaderSettings.lineHeight,
                    range: 1.0...2.5,
                    step: 0.1
                ) {
                    Task { await viewModel.saveReaderLayout() }
                }
            }
        } header: {
            Text("Reader Layout")
        }
    }

    // MARK: - Stepper Row

    private func stepperRow(
        value: Binding<Double>,
        label: String,
        identifier: String,
        range: ClosedRange<Double>,
        step: Double,
        onChanged: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Button(action: {
                let newValue = value.wrappedValue - step
                if newValue >= range.lowerBound {
                    value.wrappedValue = newValue
                    onChanged()
                }
            }) {
                Image(systemName: "minus")
                    .font(.body.weight(.medium))
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemFill))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue <= range.lowerBound)
            .accessibilityIdentifier(AccessibilityID.ReaderSettings.decrease(identifier))

            Text(label)
                .font(.subheadline)
                .monospacedDigit()
                .frame(minWidth: 44)

            Button(action: {
                let newValue = value.wrappedValue + step
                if newValue <= range.upperBound {
                    value.wrappedValue = newValue
                    onChanged()
                }
            }) {
                Image(systemName: "plus")
                    .font(.body.weight(.medium))
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemFill))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue >= range.upperBound)
            .accessibilityIdentifier(AccessibilityID.ReaderSettings.increase(identifier))
        }
    }

    // MARK: - Visibility Section

    private var visibilitySection: some View {
        Section {
            // The modern reader turns the progress off in its progress style list instead
            if !showsProgressStyle {
                Toggle("Hide progress bar", isOn: $viewModel.hideProgressBar)
                    .onChange(of: viewModel.hideProgressBar) {
                        guard !viewModel.isLoading else { return }
                        Task { await viewModel.saveVisibilitySettings() }
                    }
                    .accessibilityIdentifier(AccessibilityID.ReaderSettings.hideProgressBarToggle)
            }
            Toggle("Hide word count & reading time", isOn: $viewModel.hideWordCount)
                .onChange(of: viewModel.hideWordCount) {
                    guard !viewModel.isLoading else { return }
                    Task { await viewModel.saveVisibilitySettings() }
                }
                .accessibilityIdentifier(AccessibilityID.ReaderSettings.hideWordCountToggle)
            Toggle("Hide hero image", isOn: $viewModel.hideHeroImage)
                .onChange(of: viewModel.hideHeroImage) {
                    guard !viewModel.isLoading else { return }
                    Task { await viewModel.saveVisibilitySettings() }
                }
                .accessibilityIdentifier(AccessibilityID.ReaderSettings.hideHeroImageToggle)
            Toggle("Hide article summary", isOn: $viewModel.hideSummary)
                .onChange(of: viewModel.hideSummary) {
                    guard !viewModel.isLoading else { return }
                    Task { await viewModel.saveVisibilitySettings() }
                }
                .accessibilityIdentifier(AccessibilityID.ReaderSettings.hideSummaryToggle)
        } header: {
            Text("Visibility")
        }
    }

    // MARK: - Custom CSS Section

    private var customCSSSection: some View {
        Section {
            TextEditor(text: $viewModel.customCSS)
                .font(.system(.caption, design: .monospaced))
                .frame(minHeight: 100)
                .onChange(of: viewModel.customCSS) {
                    guard !viewModel.isLoading else { return }
                    Task { await viewModel.saveCustomCSS() }
                }
            Text("css.help.hint".localized)
                .font(.caption)
                .foregroundColor(.secondary)
        } header: {
            HStack {
                Text("Custom CSS")
                Spacer()
                Button {
                    showCSSHelp = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.subheadline)
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        FontSelectionView(viewModel: .init(
            factory: MockUseCaseFactory()
        ))
    }
    .environment(AppSettings())
}
