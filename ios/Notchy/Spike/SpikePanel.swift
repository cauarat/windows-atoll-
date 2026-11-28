import SwiftUI

// MARK: - PiP spike: the strip under the agents and the test panel (throwaway branch, never merged)
//
// Only the owner uses this build, so its labels are Portuguese and verbatim (no catalogue entries).

/// The source view PiP grows from, with the controls that matter most. It must be on screen when the
/// app leaves for the window to start by itself.
struct SpikeStrip: View {
    @EnvironmentObject private var store: PhoneStore
    @EnvironmentObject private var pip: PipController
    @EnvironmentObject private var monitor: SpikeMonitor
    @State private var showPanel = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                PipSourceRepresentable()
                if pip.mode == .videoCall { PipIslandView() }
            }
            .frame(width: 150, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08)))
            .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: "PiP · \(pip.mode == .videoCall ? "chamada de vídeo" : "quadros") · \(Int(pip.fps)) fps")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(IslandPalette.text)
                Text(verbatim: pip.active ? "janela aberta" + (pip.suspended ? " (suspensa)" : "") : (pip.possible ? "pronto" : "ainda não é possível"))
                    .font(.system(size: 11))
                    .foregroundColor(pip.active ? IslandPalette.added : IslandPalette.secondary)
                HStack(spacing: 8) {
                    smallButton(pip.active ? "Fechar" : "Abrir PiP") { pip.active ? pip.stop() : pip.start() }
                    smallButton("Painel") { showPanel = true }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(hex: "#1D1F23")))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .sheet(isPresented: $showPanel) {
            SpikePanel()
                .environmentObject(store)
                .environmentObject(pip)
                .environmentObject(monitor)
        }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(IslandPalette.text)
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}

struct SpikePanel: View {
    @EnvironmentObject private var store: PhoneStore
    @EnvironmentObject private var pip: PipController
    @EnvironmentObject private var monitor: SpikeMonitor
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [String] = []
    @State private var confirmClear = false

    static let marks = [
        "T1 outro app, janela visível",
        "T2a janela escondida na lateral",
        "T2b telefone bloqueado",
        "T3 vídeo de outro app no PiP",
        "T4 chamada de vídeo (FaceTime)",
        "Bateria: início",
        "Bateria: fim",
        "Voltei ao app",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Suportado", value: pip.supported ? "sim" : "não")
                    LabeledContent("Possível", value: pip.possible ? "sim" : "não")
                    LabeledContent("Janela", value: pip.active ? (pip.suspended ? "aberta, suspensa" : "aberta") : "fechada")
                    LabeledContent("Último evento", value: pip.lastEvent.isEmpty ? "-" : pip.lastEvent)
                    Picker("Modo", selection: $pip.mode) {
                        ForEach(PipController.Mode.allCases) { Text(verbatim: $0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Quadros por segundo", selection: $pip.fps) {
                        Text(verbatim: "30").tag(30.0)
                        Text(verbatim: "5").tag(5.0)
                        Text(verbatim: "1").tag(1.0)
                    }
                    .pickerStyle(.segmented)
                    Picker("Escada 30 → 5 → 1 fps", selection: $pip.ladderMinutes) {
                        Text(verbatim: "Desligada").tag(0)
                        Text(verbatim: "10 min cada").tag(10)
                        Text(verbatim: "20 min cada").tag(20)
                        Text(verbatim: "30 min cada").tag(30)
                    }
                    Toggle("Chamada: Mochi no relógio do app (contorno do iOS 27)", isOn: $pip.appClock)
                    Toggle("Chamada: forçar layout a cada quadro", isOn: $pip.forceLayout)
                    Toggle("Abrir sozinho ao sair do app", isOn: $pip.autoStart)
                    Toggle("Misturar com outro áudio (a música continua)", isOn: $pip.mixWithOthers)
                    Toggle("Áudio silencioso em loop (variante)", isOn: $pip.silentAudio)
                    HStack {
                        Button { pip.start() } label: { Text(verbatim: "Abrir PiP") }
                            .disabled(pip.active)
                        Spacer()
                        Button(role: .destructive) { pip.stop() } label: { Text(verbatim: "Fechar PiP") }
                            .disabled(!pip.active)
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Text(verbatim: "Picture in Picture")
                }

                Section {
                    LabeledContent("Estado", value: "\(store.status)")
                    LabeledContent("Pings / pongs", value: "\(monitor.pings) / \(monitor.pongs)")
                    LabeledContent("Último pong", value: monitor.lastPong.map { "\(Int(Date().timeIntervalSince($0))) s atrás" } ?? "nenhum")
                    LabeledContent("Conexões / quedas", value: "\(monitor.connects) / \(monitor.drops)")
                } header: {
                    Text(verbatim: "Ligação com o Mac")
                }

                Section {
                    ForEach(Self.marks, id: \.self) { mark in
                        Button { monitor.mark(mark) } label: {
                            HStack {
                                Text(verbatim: mark)
                                Spacer()
                                if monitor.lastMark == mark { Image(systemName: "checkmark").foregroundColor(.green) }
                            }
                        }
                    }
                } header: {
                    Text(verbatim: "Marcar no registro (antes de cada teste)")
                }

                Section {
                    Text(verbatim: monitor.appGroup).font(.system(size: 12, design: .monospaced))
                    Text(verbatim: monitor.widgetSaw).font(.system(size: 12))
                    Button { monitor.probeAppGroup() } label: { Text(verbatim: "Gravar e conferir de novo") }
                } header: {
                    Text(verbatim: "App Group")
                } footer: {
                    Text(verbatim: "Adicione o widget \"Notchy spike: App Group\" à Tela de Início para o outro lado do teste.")
                }

                Section {
                    ShareLink(item: SpikeLog.shared.url) { Text(verbatim: "Enviar o registro (AirDrop para o Mac)") }
                    Button(role: .destructive) { confirmClear = true } label: { Text(verbatim: "Apagar o registro") }
                    Button { lines = SpikeLog.shared.tail(60) } label: { Text(verbatim: "Atualizar as últimas linhas") }
                    ForEach(Array(lines.reversed().enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                    }
                } header: {
                    Text(verbatim: "Registro")
                }
            }
            .navigationTitle(Text(verbatim: "Teste do PiP"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Text(verbatim: "OK") }
                }
            }
            .confirmationDialog(Text(verbatim: "Apagar o registro?"), isPresented: $confirmClear) {
                Button(role: .destructive) { SpikeLog.shared.clear(); lines = [] } label: { Text(verbatim: "Apagar") }
            }
            .onAppear { lines = SpikeLog.shared.tail(60) }
        }
        .preferredColorScheme(.dark)
    }
}
