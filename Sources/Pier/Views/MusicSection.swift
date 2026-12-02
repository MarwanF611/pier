import SwiftUI

struct MusicSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let music = model.music
        SectionCard(title: "Now Playing") {
            if let player = music.nowPlaying?.player, let icon = player.icon {
                HStack(spacing: 4) {
                    Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                    Text(player.displayName)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } content: {
            if let playing = music.nowPlaying {
                PlayerView(playing: playing)
            } else if let denied = music.permissionDenied {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pier needs permission to control \(denied.displayName).")
                        .font(.callout)
                    Button("Open Privacy Settings") { music.openPrivacySettings() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            } else {
                HStack {
                    Text("Nothing playing")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ForEach(MusicPlayer.allCases.filter(\.isInstalled)) { player in
                        Button("Open \(player.displayName)") { music.open(player) }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

private struct PlayerView: View {
    @Environment(AppModel.self) private var model
    var playing: NowPlaying

    var body: some View {
        let music = model.music
        HStack(spacing: 12) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                Text(playing.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(playing.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 2) {
                    IconButton(symbol: "backward.fill", label: "Previous Track", size: 14) { music.previousTrack() }
                    IconButton(symbol: playing.isPlaying ? "pause.fill" : "play.fill",
                               label: playing.isPlaying ? "Pause" : "Play", size: 20) { music.playPause() }
                        .contentTransition(.symbolEffect(.replace))
                    IconButton(symbol: "forward.fill", label: "Next Track", size: 14) { music.nextTrack() }
                }
                .padding(.leading, -6)
            }
            Spacer(minLength: 0)
        }

        if playing.duration > 0 {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let position = playing.position(at: context.date)
                VStack(spacing: 3) {
                    UsageBar(fraction: position / playing.duration)
                    HStack {
                        Text(position.clock)
                        Spacer()
                        Text("-" + max(0, playing.duration - position).clock)
                    }
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(position.clock) of \(playing.duration.clock)")
            }
        }
    }

    private var artwork: some View {
        ZStack {
            if let image = model.music.artwork {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 60, height: 60)
        .background(.primary.opacity(0.08))
        .clipShape(.rect(cornerRadius: 11))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
        .accessibilityHidden(true)
    }
}
