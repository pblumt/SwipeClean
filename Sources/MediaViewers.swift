import AVKit
import Photos
import SwiftUI

struct ViewerItem: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

/// Abre vídeo (com player) ou foto (com zoom) em tela cheia.
struct MediaViewerView: View {
    let asset: PHAsset

    var body: some View {
        if asset.mediaType == .video {
            VideoPlayerSheet(asset: asset)
        } else {
            PhotoViewerSheet(asset: asset)
        }
    }
}

struct VideoPlayerSheet: View {
    let asset: PHAsset
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            closeButton
        }
        .onAppear { load() }
        .onDisappear { player?.pause() }
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 34))
                .foregroundColor(.white.opacity(0.85))
                .padding(16)
        }
    }

    private func load() {
        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .automatic
        PHImageManager.default().requestPlayerItem(forVideo: asset, options: opts) { item, _ in
            guard let item = item else { return }
            DispatchQueue.main.async {
                let p = AVPlayer(playerItem: item)
                self.player = p
                p.play()
            }
        }
    }
}

struct PhotoViewerSheet: View {
    let asset: PHAsset
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            AssetImageView(asset: asset)
                .scaleEffect(scale * pinch)
                .gesture(
                    MagnificationGesture()
                        .updating($pinch) { value, state, _ in
                            state = value
                        }
                        .onEnded { value in
                            scale = max(1, min(scale * value, 6))
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation { scale = 1 }
                }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 34))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(16)
            }
        }
    }
}
