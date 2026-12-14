import Photos
import SwiftUI
import UIKit

// MARK: - Imagem em tela cheia

struct AssetImageView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { load() }
    }

    private func load() {
        ImageLoader.manager.requestImage(
            for: asset,
            targetSize: ImageLoader.fullSize,
            contentMode: .aspectFit,
            options: ImageLoader.options
        ) { img, _ in
            if let img = img {
                DispatchQueue.main.async { self.image = img }
            }
        }
    }
}

// MARK: - Miniatura (grade de revisão)

struct ThumbnailView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay(
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                }
            )
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if asset.mediaType == .video {
                    Text(formatDuration(asset.duration))
                        .font(.caption2.bold())
                        .foregroundColor(.white)
                        .padding(4)
                        .shadow(radius: 2)
                }
            }
            .contentShape(Rectangle())
            .onAppear { load() }
    }

    private func load() {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = true
        opts.resizeMode = .fast
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 300, height: 300),
            contentMode: .aspectFill,
            options: opts
        ) { img, _ in
            if let img = img {
                DispatchQueue.main.async { self.image = img }
            }
        }
    }
}

// MARK: - Cartão com swipe

struct SwipeCardView: View {
    let asset: PHAsset
    @Binding var command: Decision?
    let onDecision: (Decision) -> Void
    var onTap: () -> Void = {}

    @State private var offset: CGSize = .zero
    @State private var decided = false
    private let threshold: CGFloat = 110

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24)
                .fill(Color(.secondarySystemBackground))
            AssetImageView(asset: asset)
            if asset.mediaType == .video {
                videoBadge
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 68))
                    .foregroundColor(.white.opacity(0.9))
                    .shadow(radius: 6)
                    .allowsHitTesting(false)
            }
            stamp("MANTER", color: .green, isLeft: true, amount: offset.width / threshold)
            stamp("APAGAR", color: .red, isLeft: false, amount: -offset.width / threshold)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .offset(x: offset.width, y: offset.height * 0.3)
        .rotationEffect(.degrees(Double(offset.width) / 18))
        .gesture(drag)
        .onTapGesture { onTap() }
        .onChange(of: command) { newValue in
            if let d = newValue {
                command = nil
                fly(d)
            }
        }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                if !decided { offset = value.translation }
            }
            .onEnded { value in
                if value.translation.width > threshold || value.predictedEndTranslation.width > 320 {
                    fly(.keep)
                } else if value.translation.width < -threshold || value.predictedEndTranslation.width < -320 {
                    fly(.delete)
                } else {
                    withAnimation(.spring()) { offset = .zero }
                }
            }
    }

    private func fly(_ decision: Decision) {
        guard !decided else { return }
        decided = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.easeOut(duration: 0.22)) {
            offset = CGSize(width: decision == .keep ? 700 : -700, height: offset.height)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            onDecision(decision)
        }
    }

    private func stamp(_ text: String, color: Color, isLeft: Bool, amount: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 34, weight: .heavy))
            .foregroundColor(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 4))
            .rotationEffect(.degrees(isLeft ? -15 : 15))
            .opacity(Double(min(max(amount, 0), 1)))
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLeft ? .topLeading : .topTrailing)
    }

    private var videoBadge: some View {
        VStack {
            HStack {
                Spacer()
                Label(formatDuration(asset.duration), systemImage: "video.fill")
                    .font(.caption.bold())
                    .padding(8)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
        }
        .padding(12)
    }
}
