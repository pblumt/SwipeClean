import Photos
import SwiftUI

struct PendingReviewView: View {
    @ObservedObject var store: ReviewStore
    @Environment(\.dismiss) private var dismiss

    @State private var assets: [PHAsset] = []
    @State private var confirm = false
    @State private var working = false
    @State private var failed = false

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 4)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Text("Toque numa foto para tirá-la da lista de apagar.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(assets, id: \.localIdentifier) { asset in
                            ThumbnailView(asset: asset)
                                .onTapGesture {
                                    let id = asset.localIdentifier
                                    store.restore(id)
                                    assets.removeAll { $0.localIdentifier == id }
                                }
                        }
                    }
                    .padding(.horizontal, 4)
                }

                Button(role: .destructive) {
                    confirm = true
                } label: {
                    Text("Apagar \(store.pending.count) itens (\(formatBytes(store.pendingBytes)))")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .padding(.horizontal)
                .padding(.bottom, 8)
                .disabled(store.pending.isEmpty || working)
            }
            .navigationTitle("Para apagar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
            .onAppear { assets = store.pendingAssets() }
            .confirmationDialog(
                "Apagar \(store.pending.count) itens? Eles vão para \"Apagados recentemente\" e ficam lá por 30 dias.",
                isPresented: $confirm,
                titleVisibility: .visible
            ) {
                Button("Apagar", role: .destructive) {
                    Task {
                        working = true
                        let ok = await store.commitDeletion()
                        working = false
                        if ok { dismiss() } else { failed = true }
                    }
                }
                Button("Cancelar", role: .cancel) {}
            }
            .alert("Nada foi apagado", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Você cancelou a confirmação ou houve um erro. Os itens continuam na lista.")
            }
        }
    }
}
