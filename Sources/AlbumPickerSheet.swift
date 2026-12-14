import Photos
import SwiftUI

enum AlbumService {
    static func userAlbums() -> [PHAssetCollection] {
        var result: [PHAssetCollection] = []
        let fetch = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        fetch.enumerateObjects { collection, _, _ in
            if collection.canPerform(.addContent) {
                result.append(collection)
            }
        }
        return result.sorted { ($0.localizedTitle ?? "") < ($1.localizedTitle ?? "") }
    }

    static func add(_ asset: PHAsset, to collection: PHAssetCollection) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCollectionChangeRequest(for: collection)
                request?.addAssets([asset] as NSArray)
            }
            return true
        } catch {
            return false
        }
    }

    static func createAlbum(titled title: String, adding asset: PHAsset) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                request.addAssets([asset] as NSArray)
            }
            return true
        } catch {
            return false
        }
    }
}

struct AlbumPickerSheet: View {
    let asset: PHAsset
    let onAdded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var albums: [PHAssetCollection] = []
    @State private var showNew = false
    @State private var newName = ""
    @State private var working = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newName = ""
                        showNew = true
                    } label: {
                        Label("Novo álbum…", systemImage: "plus.circle.fill")
                    }
                }
                Section("Seus álbuns") {
                    if albums.isEmpty {
                        Text("Nenhum álbum encontrado.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(albums, id: \.localIdentifier) { album in
                        Button {
                            choose(album)
                        } label: {
                            HStack {
                                Image(systemName: "rectangle.stack")
                                Text(album.localizedTitle ?? "Sem nome")
                                Spacer()
                            }
                        }
                    }
                }
            }
            .disabled(working)
            .alert("Novo álbum", isPresented: $showNew) {
                TextField("Nome do álbum", text: $newName)
                Button("Criar e adicionar") { create() }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("A foto será adicionada ao álbum novo.")
            }
            .navigationTitle("Adicionar ao álbum")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
            .onAppear { albums = AlbumService.userAlbums() }
        }
        .alert("Não foi possível adicionar", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Tente de novo. A foto não foi adicionada ao álbum.")
        }
    }

    private func choose(_ album: PHAssetCollection) {
        working = true
        Task {
            let ok = await AlbumService.add(asset, to: album)
            working = false
            if ok {
                onAdded()
                dismiss()
            } else {
                failed = true
            }
        }
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        working = true
        Task {
            let ok = await AlbumService.createAlbum(titled: name, adding: asset)
            working = false
            if ok {
                onAdded()
                dismiss()
            } else {
                failed = true
            }
        }
    }
}
