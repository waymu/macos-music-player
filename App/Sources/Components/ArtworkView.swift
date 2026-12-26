import PlayerCore
import SwiftUI

extension ArtworkProvider {
    /// The app-wide artwork loader and cache.
    static let shared = ArtworkProvider()
}

extension EnvironmentValues {
    /// Shared artwork loader/cache. The default is the shared instance (an `@Entry` default is evaluated on
    /// every read, so it must not create a new provider with an empty cache).
    @Entry var artworkProvider: ArtworkProvider = .shared
}

/// Square album artwork for a track, loaded lazily at the right pixel size, with a neutral placeholder.
struct ArtworkView: View {
    let track: Track?
    var size: CGFloat
    var cornerRadius: CGFloat = 4

    @Environment(\.artworkProvider) private var provider
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4, weight: .regular))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(.separator, lineWidth: 0.5)
        }
        .task(id: LoadKey(trackID: track?.id, url: track?.url, pixels: Int(size * displayScale))) {
            await load()
        }
        .accessibilityHidden(true)
    }

    private struct LoadKey: Hashable {
        let trackID: Track.ID?
        let url: URL?
        let pixels: Int
    }

    private func load() async {
        guard let track, track.metadata.hasArtwork else {
            image = nil
            return
        }
        let loaded = await provider.image(for: track.url, maxPixelSize: Int(size * displayScale))
        guard !Task.isCancelled else { return }
        image = loaded
    }
}
