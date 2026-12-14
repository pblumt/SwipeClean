import Photos
import SwiftUI

enum ActiveSheet: Identifiable {
    case review
    case filters
    case album(ViewerItem)

    var id: String {
        switch self {
        case .review: return "review"
        case .filters: return "filters"
        case .album(let item): return "album-" + item.id
        }
    }
}

struct ContentView: View {
    @StateObject private var store = ReviewStore()
    @Environment(\.scenePhase) private var scenePhase

    @State private var command: Decision?
    @State private var activeSheet: ActiveSheet?
    @State private var viewer: ViewerItem?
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
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        activeSheet = .filters
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                    Menu {
                        Button("Zerar progresso", role: .destructive) {
                            showReset = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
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
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .review:
                    PendingReviewView(store: store)
                case .filters:
                    FilterSheet(settings: store.settings, years: store.availableYears) { newSettings in
                        store.apply(newSettings)
                    }
                case .album(let item):
                    AlbumPickerSheet(asset: item.asset) {
                        store.keepAfterAlbum(item.asset)
                    }
                }
            }
            .fullScreenCover(item: $viewer) { item in
                MediaViewerView(asset: item.asset)
            }
        }
        .task { store.requestAccess() }
        .onChange(of: scenePhase) { phase in
            if phase != .active { store.save() }
        }
        .onChange(of: store.isGrouping) { grouping in
            // Mantém a tela acesa enquanto analisa as fotos
            UIApplication.shared.isIdleTimerDisabled = grouping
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
            } else if store.settings.groupSimilar {
                groupContent
            } else if let asset = store.current {
                SwipeCardView(
                    asset: asset,
                    command: $command,
                    onDecision: { decision in store.decide(decision) },
                    onTap: { viewer = ViewerItem(asset: asset) }
                )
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
                    activeSheet = .review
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

    @ViewBuilder
    private var groupContent: some View {
        if store.isGrouping {
            groupingView
        } else if let group = store.currentGroup {
            GroupReviewView(
                group: group,
                canUndo: store.canUndo,
                onUndo: { store.undoGroup() },
                onConfirm: { keepIDs in store.decideGroup(keeping: keepIDs) },
                onView: { asset in viewer = ViewerItem(asset: asset) }
            )
            .id(group.first?.localIdentifier ?? "grupo")
        } else {
            doneView
        }
    }

    private var groupingView: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView(value: store.groupingProgress)
                .padding(.horizontal, 40)
            Text("Analisando fotos… \(Int(store.groupingProgress * 100))%")
                .font(.footnote)
                .foregroundColor(.secondary)
            Text("Na primeira vez pode demorar alguns minutos. Deixe o app aberto.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal, 40)
            Button("Cancelar") { store.cancelGrouping() }
                .buttonStyle(.bordered)
            Spacer()
        }
    }

    private var statsHeader: some View {
        VStack(spacing: 2) {
            if store.settings.groupSimilar {
                Text("Grupos restantes: \(store.groupsRemaining) · Marcadas para apagar: \(store.pending.count)")
            } else {
                Text("Restam \(store.remaining) · Marcadas para apagar: \(store.pending.count)")
            }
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
        HStack(spacing: 20) {
            circleButton("arrow.uturn.backward", color: .orange, size: 52) {
                store.undo()
            }
            .disabled(!store.canUndo)

            circleButton("xmark", color: .red, size: 68) {
                command = .delete
            }

            circleButton("checkmark", color: .green, size: 68) {
                command = .keep
            }

            circleButton("rectangle.stack.badge.plus", color: .blue, size: 52) {
                if let asset = store.current {
                    activeSheet = .album(ViewerItem(asset: asset))
                }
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
            if store.settings.groupSimilar {
                Text("Acabaram os grupos de fotos parecidas! 🎉")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text("Para ver as outras fotos, desligue \"Agrupar fotos parecidas\" nos filtros.")
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Tudo revisado! 🎉")
                    .font(.title2.bold())
            }
            if !store.pending.isEmpty {
                Text("Falta só confirmar o que está marcado para apagar.")
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal)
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
        if asset.mediaType == .video { parts.append("Vídeo (toque para assistir)") }
        if asset.mediaSubtypes.contains(.photoScreenshot) { parts.append("Captura de tela") }
        if asset.mediaSubtypes.contains(.photoLive) { parts.append("Live Photo") }
        return parts.joined(separator: " · ")
    }
}
