import SwiftUI

struct MobileNowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                Spacer()
                Text("正在播放")
                    .font(.headline)
                Spacer()
                Color.clear.frame(width: 36, height: 36)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)

            GeometryReader { proxy in
                let artSide = min(proxy.size.width - 64, proxy.size.height * 0.42, 340)
                VStack(spacing: 20) {
                    Spacer(minLength: 8)
                    MobileArtworkImage(data: player.currentTrack?.artworkData, size: max(180, artSide))
                        .shadow(color: .black.opacity(0.2), radius: 24, y: 10)

                    VStack(spacing: 5) {
                        Text(player.currentTrack?.displayTitle ?? "")
                            .font(.title2.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(player.currentTrack?.displayArtist ?? "")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    VStack(spacing: 6) {
                        Slider(
                            value: Binding(
                                get: { player.currentTime },
                                set: { player.seek($0) }
                            ),
                            in: 0...max(player.duration, 0.01)
                        )
                        .disabled(player.duration <= 0)
                        HStack {
                            Text(TimeFormatting.string(player.currentTime))
                            Spacer()
                            Text(TimeFormatting.string(player.duration))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 30) {
                        Button { player.playPrevious() } label: {
                            Image(systemName: "backward.fill").font(.title2)
                        }
                        Button { player.togglePlay() } label: {
                            Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 68))
                        }
                        Button { player.playNext() } label: {
                            Image(systemName: "forward.fill").font(.title2)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(player.queue.isEmpty)

                    Spacer(minLength: 16)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
            }
        }
        .background(.regularMaterial)
        .presentationDragIndicator(.visible)
    }
}
