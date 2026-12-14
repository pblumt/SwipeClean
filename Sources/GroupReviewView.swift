import Photos
import SwiftUI
import UIKit

enum CellState {
    case neutral
    case keep
    case delete
}

struct GroupReviewView: View {
    let group: [PHAsset]
    let canUndo: Bool
    let onUndo: () -> Void
    let onConfirm: (Set<String>) -> Void
    let onView: (PHAsset) -> Void

    @State private var selected: Set<String> = []
    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    private var allIDs: Set<String> {
        Set(group.map { $0.localIdentifier })
    }

    var body: some View {
        VStack(spacing: 10) {
            Text("\(group.count) fotos parecidas — toque nas que quer MANTER")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            Text(hint)
                .font(.footnote)
                .foregroundColor(.secondary)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(group, id: \.localIdentifier) { asset in
                        GroupCellView(asset: asset, state: cellState(asset), onZoom: { onView(asset) })
                            .onTapGesture { toggle(asset.localIdentifier) }
                    }
                }
                .padding(.horizontal)
            }

            HStack(spacing: 12) {
                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.title3.bold())
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(.orange)
                .disabled(!canUndo)

                Button("Manter todas") {
                    onConfirm(allIDs)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    onConfirm(selected)
                } label: {
                    Text("Confirmar")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(selected.isEmpty)
            }
            .padding(.horizontal)
        }
    }

    private var hint: String {
        if selected.isEmpty {
            return "Escolha as melhores; o resto será marcado para apagar."
        }
        return "Mantendo \(selected.count) · \(group.count - selected.count) marcadas para apagar"
    }

    private func cellState(_ asset: PHAsset) -> CellState {
        if selected.isEmpty { return .neutral }
        return selected.contains(asset.localIdentifier) ? .keep : .delete
    }

    private func toggle(_ id: String) {
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
    }
}

struct GroupCellView: View {
    let asset: PHAsset
    let state: CellState
    let onZoom: () -> Void

    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay(
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ProgressView()
                    }
                }
            )
            .clipped()
            .overlay(state == .delete ? Color.red.opacity(0.35) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(state == .keep ? Color.green : Color.clear, lineWidth: 5)
            )
            .overlay(alignment: .topLeading) { badge }
            .overlay(alignment: .bottomTrailing) {
                Button(action: onZoom) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.bold())
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .onAppear { load() }
    }

    @ViewBuilder
    private var badge: some View {
        switch state {
        case .keep:
            Image(systemName: "checkmark.circle.fill")
                .font(.title)
                .foregroundColor(.green)
                .background(Circle().fill(Color.white))
                .padding(6)
        case .delete:
            Image(systemName: "trash.circle.fill")
                .font(.title)
                .foregroundColor(.red)
                .background(Circle().fill(Color.white))
                .padding(6)
        case .neutral:
            EmptyView()
        }
    }

    private func load() {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = true
        opts.resizeMode = .fast
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 600, height: 800),
            contentMode: .aspectFill,
            options: opts
        ) { img, _ in
            if let img = img {
                DispatchQueue.main.async { self.image = img }
            }
        }
    }
}
