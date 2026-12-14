import SwiftUI

struct FilterSheet: View {
    @State private var draft: FilterSettings
    let years: [Int]
    let onApply: (FilterSettings) -> Void
    @Environment(\.dismiss) private var dismiss

    init(settings: FilterSettings, years: [Int], onApply: @escaping (FilterSettings) -> Void) {
        _draft = State(initialValue: settings)
        self.years = years
        self.onApply = onApply
    }

    private var sensitivityBinding: Binding<Double> {
        Binding(
            get: { Double(draft.sensitivity) },
            set: { draft.sensitivity = Int($0.rounded()) }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Ordem e tipo") {
                    Picker("Ordem", selection: $draft.sort) {
                        ForEach(SortMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    Picker("Tipo", selection: $draft.media) {
                        ForEach(MediaFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                }

                Section(header: Text("Período")) {
                    Picker("Ano", selection: $draft.year) {
                        Text("Todos").tag(Int?.none)
                        ForEach(years, id: \.self) { y in
                            Text(String(y)).tag(Int?.some(y))
                        }
                    }
                    if draft.year != nil {
                        Picker("Mês", selection: $draft.month) {
                            Text("O ano todo").tag(Int?.none)
                            ForEach(1...12, id: \.self) { m in
                                Text(Calendar.current.monthSymbols[m - 1].capitalized).tag(Int?.some(m))
                            }
                        }
                    }
                }

                Section(
                    header: Text("Fotos parecidas"),
                    footer: Text("Junta fotos parecidas tiradas em sequência para você escolher as melhores e apagar o resto. Só analisa fotos (vídeos ficam de fora) e só mostra quem tem parecida. Na primeira vez pode levar alguns minutos; depois o resultado fica salvo.")
                ) {
                    Toggle("Agrupar fotos parecidas", isOn: $draft.groupSimilar)
                    if draft.groupSimilar {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Sensibilidade: \(draft.sensitivity)")
                            Slider(value: sensitivityBinding, in: 2...16, step: 1)
                            HStack {
                                Text("Quase idênticas")
                                Spacer()
                                Text("Bem parecidas")
                            }
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Filtros")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplicar") {
                        onApply(draft)
                        dismiss()
                    }
                }
            }
            .onChange(of: draft.year) { newYear in
                if newYear == nil { draft.month = nil }
            }
        }
    }
}
