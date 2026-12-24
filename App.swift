// Janela e menu para gravar tecla → abrir app, site ou pasta.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Bootstrap {
    static let isTest = CommandLine.arguments.contains("--self-test")
}

struct PrimaMark: View {
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let url = Bundle.main.url(forResource: "Logo", withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "keyboard")
                    .font(.system(size: size * 0.46))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

@MainActor
final class Model: ObservableObject {
    static let shared = Model()

    @Published var bindings: [KeyBinding] = []
    @Published var enabled = true
    @Published var trusted = false
    @Published var status = "Nenhum atalho disparado ainda."
    @Published var launchAtLogin = false
    @Published var launchMessage = ""
    @Published var editor: EditorRoute?
    @Published var recorded: KeyChord?
    @Published var recording = false

    private var loading = true

    private init() {
        guard !Bootstrap.isTest else { return }
        if let file = ConfigStore.load() {
            bindings = file.bindings
            enabled = file.enabled
        }
        loading = false
        HotkeyCenter.shared.onFire = { [weak self] binding in
            DispatchQueue.main.async {
                self?.status = binding.chord.label + " · " + binding.action.summary
                ActionRunner.perform(binding.action) { message in
                    self?.status = message
                }
            }
        }
        HotkeyCenter.shared.onCaptureCancel = { [weak self] in
            DispatchQueue.main.async { self?.recording = false }
        }
        HotkeyCenter.shared.setEnabled(enabled)
        HotkeyCenter.shared.setBindings(bindings)
        launchAtLogin = LoginItem.isEnabled
    }

    func refreshTrust(prompt: Bool) {
        guard !Bootstrap.isTest else { return }
        if prompt && !PrivacySettings.accessibilityGranted {
            PrivacySettings.promptAccessibility()
        }
        let installed = HotkeyCenter.shared.install()
        trusted = installed && PrivacySettings.accessibilityGranted
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        HotkeyCenter.shared.setEnabled(value)
        persist()
    }

    func setLaunch(_ value: Bool) {
        do {
            try LoginItem.setEnabled(value)
            launchAtLogin = LoginItem.isEnabled
            launchMessage = launchAtLogin ? "Abre junto com o Mac." : ""
        } catch {
            launchAtLogin = LoginItem.isEnabled
            launchMessage = error.localizedDescription
        }
    }

    func upsert(_ binding: KeyBinding) {
        if let index = bindings.firstIndex(where: { $0.id == binding.id }) {
            bindings[index] = binding
        } else {
            bindings.append(binding)
        }
        HotkeyCenter.shared.setBindings(bindings)
        persist()
    }

    func delete(_ binding: KeyBinding) {
        bindings.removeAll { $0.id == binding.id }
        HotkeyCenter.shared.setBindings(bindings)
        persist()
    }

    func setBindingEnabled(_ binding: KeyBinding, _ value: Bool) {
        guard let index = bindings.firstIndex(where: { $0.id == binding.id }) else { return }
        bindings[index].enabled = value
        HotkeyCenter.shared.setBindings(bindings)
        persist()
    }

    func chordTaken(_ chord: KeyChord, except id: UUID?) -> Bool {
        bindings.contains { $0.chord == chord && $0.id != id }
    }

    func addClaudeF12() {
        guard let claude = claudeApp() else { return }
        let chord = KeyChord(keyCode: 111, command: false, option: false, control: false, shift: false)
        guard !chordTaken(chord, except: nil) else { return }
        upsert(KeyBinding(id: UUID(), chord: chord, action: .openApp(claude), enabled: true))
    }

    func beginRecording() {
        recorded = nil
        recording = true
        HotkeyCenter.shared.setCapture { [weak self] chord in
            DispatchQueue.main.async {
                self?.recorded = chord
                self?.recording = false
            }
        }
    }

    func stopRecording() {
        recording = false
        HotkeyCenter.shared.setCapture(nil)
    }

    private func persist() {
        guard !loading else { return }
        do {
            try ConfigStore.save(ConfigFile(version: 1, enabled: enabled, bindings: bindings))
        } catch {
            status = "Não consegui salvar: \(error.localizedDescription)"
        }
    }
}

struct EditorRoute: Identifiable {
    let id = UUID()
    var binding: KeyBinding?
}

@main
struct TeclasApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Model.shared

    init() {
        if Bootstrap.isTest {
            exit(runSelfTest())
        }
    }

    var body: some Scene {
        Window("Prima", id: "main") {
            ContentView(model: model)
        }
        .defaultSize(width: 720, height: 640)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.enabled && model.trusted ? "keyboard" : "keyboard.badge.exclamationmark")
        }

        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Novo atalho") { model.editor = EditorRoute(binding: nil) }
                    .keyboardShortcut("n")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { Model.shared.refreshTrust(prompt: true) }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            DispatchQueue.main.async {
                if !Model.shared.trusted { Model.shared.refreshTrust(prompt: false) }
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Model.shared.refreshTrust(prompt: false)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        HotkeyCenter.shared.setCapture(nil)
    }
}

struct MenuContent: View {
    @ObservedObject var model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Toggle("Atalhos ativos", isOn: Binding(
            get: { model.enabled },
            set: { model.setEnabled($0) }
        ))
        Divider()
        if model.bindings.isEmpty {
            Text("Nenhum atalho")
        } else {
            ForEach(model.bindings) { binding in
                Button(binding.chord.label + "  " + binding.action.summary) {
                    ActionRunner.perform(binding.action) { model.status = $0 }
                }
                .disabled(!binding.enabled || !model.enabled)
            }
        }
        Divider()
        Button("Configurar atalhos…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("Encerrar Prima") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

struct ContentView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !model.trusted { permissionBanner }
            Divider()
            if model.bindings.isEmpty {
                empty
            } else {
                list
            }
            Divider()
            footer
        }
        .frame(minWidth: 680, minHeight: 560)
        .sheet(item: $model.editor) { route in
            EditorSheet(model: model, existing: route.binding)
        }
        .onDisappear { model.stopRecording() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            PrimaMark(size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text("Prima").font(.title2.weight(.semibold))
                Text("Aperte uma tecla. Abre o que você escolheu.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("Atalhos ativos", isOn: Binding(
                get: { model.enabled },
                set: { model.setEnabled($0) }
            ))
            .toggleStyle(.switch)
        }
        .padding(20)
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("O macOS ainda não deixou o Prima segurar tecla. Ative o Prima em Acessibilidade. Se pedir Monitoramento de Entrada, ative também. Se marcou e nada mudou, encerre pelo ícone do teclado na barra de menus e abra de novo.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Abrir Acessibilidade") { PrivacySettings.open("Accessibility") }
                Button("Abrir Monitoramento de Entrada") { PrivacySettings.open("ListenEvent") }
                Button("Já ativei") { model.refreshTrust(prompt: false) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.15))
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            PrimaMark(size: 72)
            Text("Nenhum atalho ainda.")
                .font(.headline)
            Text("Um bom começo no F75 é o F12. O botão de volume do teclado continua só no volume.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack {
                Button("Adicionar atalho") { model.editor = EditorRoute(binding: nil) }
                    .keyboardShortcut("n", modifiers: [.command])
                    .buttonStyle(.borderedProminent)
                if claudeApp() != nil && !model.chordTaken(f12, except: nil) {
                    Button("F12 abre o Claude") { model.addClaudeF12() }
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List {
            ForEach(model.bindings) { binding in
                BindingRow(model: model, binding: binding)
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Adicionar atalho") { model.editor = EditorRoute(binding: nil) }
                    .buttonStyle(.borderedProminent)
                if claudeApp() != nil && !model.chordTaken(f12, except: nil) {
                    Button("F12 abre o Claude") { model.addClaudeF12() }
                }
                Spacer()
                Toggle("Abrir ao iniciar a sessão", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunch($0) }
                ))
            }
            if !model.launchMessage.isEmpty {
                Text(model.launchMessage).font(.caption).foregroundStyle(.secondary)
            }
            Text(model.status).font(.caption).foregroundStyle(.secondary)
            Text("Só as teclas desta lista são interceptadas. O resto digita normal. O botão de volume do AULA F75 só mexe no volume.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Abrir ajuste das teclas de função") { PrivacySettings.openKeyboard() }
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(16)
    }

    private var f12: KeyChord {
        KeyChord(keyCode: 111, command: false, option: false, control: false, shift: false)
    }
}

struct BindingRow: View {
    @ObservedObject var model: Model
    let binding: KeyBinding
    @State private var confirmDelete = false

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(binding.chord.label)
                    .font(.title3.monospaced())
                Text(binding.action.summary)
                    .font(.callout)
                    .foregroundStyle(binding.action.isMissing ? Color.red : Color.secondary)
                if binding.action.isMissing {
                    Text("Não encontrei no disco.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { binding.enabled },
                set: { model.setBindingEnabled(binding, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .help(binding.enabled ? "Atalho ligado" : "Atalho desligado")
            Button("Editar") { model.editor = EditorRoute(binding: binding) }
            Button("Apagar") { confirmDelete = true }
        }
        .padding(.vertical, 4)
        .confirmationDialog("Apagar o atalho \(binding.chord.label)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Apagar", role: .destructive) { model.delete(binding) }
            Button("Cancelar", role: .cancel) {}
        }
    }

    @ViewBuilder private var icon: some View {
        switch binding.action {
        case .openApp(let app), .toggleApp(let app):
            if let url = app.resolvedURL() {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 32, height: 32)
            } else {
                Image(systemName: "questionmark.app").frame(width: 32)
            }
        case .openURL:
            Image(systemName: "globe").frame(width: 32)
        case .openFolder:
            Image(systemName: "folder").frame(width: 32)
        }
    }
}

struct EditorSheet: View {
    @ObservedObject var model: Model
    let existing: KeyBinding?
    @Environment(\.dismiss) private var dismiss

    @State private var chord: KeyChord?
    @State private var kind: ActionKind = .openApp
    @State private var app: AppRef?
    @State private var urlText = ""
    @State private var folder = ""
    @State private var query = ""
    @State private var apps: [AppRef] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "Novo atalho" : "Editar atalho")
                .font(.title3.weight(.semibold))

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tecla").font(.subheadline.weight(.semibold))
                    Text(chord?.label ?? "Nenhuma")
                        .font(.title3.monospaced())
                        .lineLimit(1)
                }
                .frame(minWidth: 88, alignment: .leading)
                Spacer(minLength: 8)
                Button(model.recording ? "Pressione a tecla…" : "Gravar tecla") {
                    if model.recording { model.stopRecording() }
                    else { model.beginRecording() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(false)
                Button("Usar Esc") { chord = KeyChord(keyCode: 53, command: false, option: false, control: false, shift: false) }
            }
            Text(model.recording
                 ? "Esc cancela a gravação. Modificadores (⌘ ⌥ ⌃ ⇧) podem acompanhar a tecla."
                 : "Clique em Gravar e aperte a tecla que quer usar, sozinha ou com modificador.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let chord, chord.grabsTyping {
                Text("Sem ⌘ ⌥ ⌃ ou ⇧, essa tecla deixa de digitar em todo o Mac enquanto o Prima estiver aberto. No F75, F1–F12 evitam isso.")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let chord, model.chordTaken(chord, except: existing?.id) {
                Text("Essa tecla já está em outro atalho.")
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Picker("Ação", selection: $kind) {
                ForEach(ActionKind.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.menu)

            actionFields

            HStack {
                Spacer()
                Button("Cancelar") { close() }
                Button("Salvar") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            apps = installedApps()
            if let existing {
                chord = existing.chord
                switch existing.action {
                case .openApp(let ref):
                    kind = .openApp
                    app = ref
                case .toggleApp(let ref):
                    kind = .toggleApp
                    app = ref
                case .openURL(let raw):
                    kind = .openURL
                    urlText = raw
                case .openFolder(let path):
                    kind = .openFolder
                    folder = path
                }
            }
        }
        .onChange(of: model.recorded) { _, value in
            if let value { chord = value }
        }
        .onDisappear { model.stopRecording() }
    }

    @ViewBuilder private var actionFields: some View {
        switch kind {
        case .openApp, .toggleApp:
            if let app {
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.resolvedURL()?.path ?? app.path))
                        .resizable().frame(width: 24, height: 24)
                    Text(app.name)
                    Spacer()
                    Button("Trocar") { self.app = nil }
                        .buttonStyle(.borderless)
                }
            }
            TextField("Buscar aplicativo", text: $query)
                .textFieldStyle(.roundedBorder)
            List(filtered, id: \.path) { item in
                Button {
                    app = item
                } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                            .resizable().frame(width: 18, height: 18)
                        Text(item.name)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if app?.path == item.path {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            .frame(height: 168)
            Button("Procurar no Finder…") {
                if let picked = pickApplication() { app = picked }
            }
        case .openURL:
            TextField("claude.ai ou https://…", text: $urlText)
                .textFieldStyle(.roundedBorder)
        case .openFolder:
            HStack {
                Text(folder.isEmpty ? "Nenhuma pasta" : (folder as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Escolher…") {
                    if let url = pickFolder() { folder = url.path }
                }
            }
        }
    }

    private var filtered: [AppRef] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }

    private var canSave: Bool {
        guard let chord else { return false }
        if model.chordTaken(chord, except: existing?.id) { return false }
        switch kind {
        case .openApp, .toggleApp: return app != nil
        case .openURL: return normalizeWebURL(urlText) != nil
        case .openFolder: return !folder.isEmpty
        }
    }

    private func save() {
        guard let chord else { return }
        let action: KeyAction
        switch kind {
        case .openApp: action = .openApp(app!)
        case .toggleApp: action = .toggleApp(app!)
        case .openURL: action = .openURL(normalizeWebURL(urlText)?.absoluteString ?? urlText)
        case .openFolder: action = .openFolder(folder)
        }
        let binding = KeyBinding(id: existing?.id ?? UUID(), chord: chord, action: action, enabled: existing?.enabled ?? true)
        model.upsert(binding)
        close()
    }

    private func close() {
        model.stopRecording()
        dismiss()
    }
}

func pickApplication() -> AppRef? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.prompt = "Escolher"
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    return AppRef(url: url)
}

func pickFolder() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Escolher"
    guard panel.runModal() == .OK else { return nil }
    return panel.url
}
