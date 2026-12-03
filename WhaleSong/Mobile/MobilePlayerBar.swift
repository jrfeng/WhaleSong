import SwiftUI

struct MobilePlayerBar: View {
    @Environment(PlayerController.self) private var player
    @Binding var showNowPlaying: Bool

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: player.currentTime, total: max(player.duration, 0.01))
                .tint(.accentColor)
            HStack(spacing: 12) {
                Button {
                    showNowPlaying = true
                } label: {
                    HStack(spacing: 10) {
                        MobileArtworkImage(data: player.currentTrack?.artworkData, size: 38)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(player.currentTrack?.displayTitle ?? "")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(player.currentTrack?.displayArtist ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                Button {
                    player.togglePlay()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)

                Button {
                    player.playNext()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.body)
                        .frame(width: 36, height: 40)
                }
                .buttonStyle(.plain)
                .disabled(player.queue.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }
}
