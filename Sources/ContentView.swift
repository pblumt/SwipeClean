import Photos
import SwiftUI

struct ContentView: View {
    @StateObject private var store = ReviewStore()
    @Environment(\.scenePhase) private var scenePhase

    @State private var command: Decision?
    @State private var showReview = false
    @State private var showReset = false

    var body: some View {
        NavigationStack {
            Group {
                switch store.authStatus {
                case .authorized, .limited:
                    mainView
                case .notDetermined:
                    ProgressView()
                default:
                    deniedView
                }
            }
            .navigationTitle("SwipeClean")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Picker("Ordem", selection: $store.sortMode) {
                            ForEach(SortMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        Picker("Mostrar", selection: $store.filter) {
                            ForEach(MediaFilter.allCases) { f in
                                Text(f.rawValue).tag(f)
                            }
                        }
                        Divider()
                        Button("Zerar progresso", role: .destructive) {
                            showReset = true
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .confirmationDialog(
                "Zerar o progresso? Todas as fotos que você já mantinha voltam a aparecer.",
                isPresented: $showReset,
                titleVisibility: .visible
            ) {
                Button("Zerar", role: .destructive) { store.resetProgress() }
                Button("Cancelar", role: .cancel) {}
            }
        }
        .task { store.requestAccess() }
        .onChange(of: scenePhase) { phase in
            if phase != .active { store.save() }
        }
        .sheet(isPresented: $showReview) {
            PendingReviewView(store: store)
        }
    }

    // MARK: - Tela principal

    private var mainView: some View {
        VStack(spacing: 12) {
            statsHeader

            if store.isLoading {
                Spacer()
                ProgressView("Carregando fotos…")
                Spacer()
            } else if let asset = store.current {
                SwipeCardView(asset: asset, command: $command) { decision in
                    store.decide(decision)
                }
                .id(asset.localIdentifier)
                .padding(.horizontal)

                Text(infoText(asset))
                    .font(.footnote)
                    .foregroundColor(.secondary)

                actionButtons
            } else {
                doneView
            }

            if !store.pending.isEmpty {
                Button {
                    showReview = true
                } label: {
                    Label("Revisar e apagar \(store.pending.count) (\(formatBytes(store.pendingBytes)))",
                          systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .padding(.horizontal)
            }
        }
        .padding(.bottom, 8)
    }

    private var statsHeader: some View {
        VStack(spacing: 2) {
            Text("Restam \(store.remaining) · Marcadas para apagar: \(store.pending.count)")
            if store.deletedCount > 0 {
                Text("Já apagadas: \(store.deletedCount) · \(formatBytes(store.freedBytes)) liberados")
            }
            if store.authStatus == .limited {
                Text("Acesso limitado: só as fotos liberadas aparecem. Mude em Ajustes > SwipeClean > Fotos.")
                    .foregroundColor(.orange)
            }
        }
        .font(.footnote)
        .foregroundColor(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal)
    }

    private var actionButtons: some View {
        HStack(spacing: 28) {
            circleButton("arrow.uturn.backward", color: .orange, size: 52) {
                store.undo()
            }
            .disabled(store.index == 0)

            circleButton("xmark", color: .red, size: 68) {
                command = .delete
            }

            circleButton("checkmark", color: .green, size: 68) {
                command = .keep
            }
        }
        .padding(.vertical, 4)
    }

    private func circleButton(_ symbol: String, color: Color, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.bold())
                .foregroundColor(color)
                .frame(width: size, height: size)
                .background(Circle().fill(Color(.secondarySystemBackground)))
                .overlay(Circle().stroke(color, lineWidth: 2))
        }
    }

    private var doneView: some View {
        VStack(spacing: 12) {
            Spacer()
            Text("Tudo revisado! 🎉")
                .font(.title2.bold())
            if !store.pending.isEmpty {
                Text("Falta só confirmar o que está marcado para apagar.")
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
    }

    private var deniedView: some View {
        VStack(spacing: 16) {
            Text("Sem acesso às fotos")
                .font(.title3.bold())
            Text("Libere o acesso em Ajustes > SwipeClean > Fotos (\"Acesso total\").")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            Button("Abrir Ajustes") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private func infoText(_ asset: PHAsset) -> String {
        var parts: [String] = []
        if let date = asset.creationDate {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if asset.mediaType == .video { parts.append("Vídeo") }
        if asset.mediaSubtypes.contains(.photoScreenshot) { parts.append("Captura de tela") }
        if asset.mediaSubtypes.contains(.photoLive) { parts.append("Live Photo") }
        return parts.joined(separator: " · ")
    }
}
