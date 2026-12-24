import SwiftUI

struct MiniPlayerView: View {
    var viewModel: SpeechPlayerViewModel
    var onTap: () -> Void
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            MiniPlayerProgressBar(viewModel: viewModel)

            HStack(spacing: 12) {
                Button(action: onTap) {
                    MiniPlayerTitle(viewModel: viewModel)
                }
                .buttonStyle(.plain)

                // Play/Pause
                Button(action: {
                    if viewModel.isSpeaking {
                        viewModel.pause()
                    } else {
                        viewModel.resume()
                    }
                }) {
                    Image(systemName: viewModel.isSpeaking ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundColor(.accentColor)
                        .frame(width: 44, height: 44)
                }

                // Close
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }
}

// The position changes with every spoken word. Reading it in views of their own keeps
// the buttons from being rebuilt under a finger, which made them miss taps.

private struct MiniPlayerProgressBar: View {
    var viewModel: SpeechPlayerViewModel

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: geometry.size.width * viewModel.articleProgress, height: 2)
        }
        .frame(height: 2)
    }
}

private struct MiniPlayerTitle: View {
    var viewModel: SpeechPlayerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(viewModel.currentItem?.title ?? "")
                .font(.subheadline)
                .fontWeight(.medium)
                .lineLimit(1)

            if viewModel.queueCount > 1 {
                Text("\(viewModel.queueCount) \(String(localized: "articles in queue"))")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}
