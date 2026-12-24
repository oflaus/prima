// Modelos, nomes de tecla e a decisão de interceptar ou deixar passar.
// O tap em si está no Engine. Aqui fica o que dá para testar sem o teclado.

import AppKit
import Carbon.HIToolbox
import Foundation

struct KeyChord: Codable, Equatable, Hashable {
    var keyCode: UInt16
    var command: Bool
    var option: Bool
    var control: Bool
    var shift: Bool

    /// Ordem usada pelo macOS: ⌃ ⌥ ⇧ ⌘
    var label: String {
        var text = ""
        if control { text += "⌃" }
        if option { text += "⌥" }
        if shift { text += "⇧" }
        if command { text += "⌘" }
        text += KeyNames.name(keyCode)
        return text
    }

    /// Sem modificador, a tecla deixa de digitar no Mac inteiro.
    var grabsTyping: Bool {
        !command && !option && !control && !shift && !KeyNames.isFunctionKey(keyCode)
    }
}

struct AppRef: Codable, Equatable, Hashable {
    var name: String
    var path: String
    var bundleID: String?

    init(name: String, path: String, bundleID: String?) {
        self.name = name
        self.path = path
        self.bundleID = bundleID
    }

    init(url: URL) {
        path = url.path
        let bundle = Bundle(url: url)
        bundleID = bundle?.bundleIdentifier
        let display = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        let short = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
        name = display ?? short ?? url.deletingPathExtension().lastPathComponent
    }

    func resolvedURL() -> URL? {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url
        }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

enum KeyAction: Codable, Equatable {
    case openApp(AppRef)
    case toggleApp(AppRef)
    case openURL(String)
    case openFolder(String)

    var summary: String {
        switch self {
        case .openApp(let app): return "Abrir \(app.name)"
        case .toggleApp(let app): return "Abrir ou esconder \(app.name)"
        case .openURL(let raw): return raw
        case .openFolder(let path): return (path as NSString).abbreviatingWithTildeInPath
        }
    }

    var isMissing: Bool {
        switch self {
        case .openApp(let app), .toggleApp(let app):
            return app.resolvedURL() == nil
        case .openFolder(let path):
            var isDir: ObjCBool = false
            return !FileManager.default.fileExists(atPath: path, isDirectory: &isDir) || !isDir.boolValue
        case .openURL:
            return false
        }
    }
}

struct KeyBinding: Codable, Equatable, Identifiable {
    var id: UUID
    var chord: KeyChord
    var action: KeyAction
    var enabled: Bool
}

enum ActionKind: String, CaseIterable, Identifiable {
    case openApp, toggleApp, openURL, openFolder
    var id: String { rawValue }
    var label: String {
        switch self {
        case .openApp: return "Abrir aplicativo"
        case .toggleApp: return "Abrir ou esconder"
        case .openURL: return "Abrir site"
        case .openFolder: return "Abrir pasta"
        }
    }
}

enum TapDecision: Equatable {
    case pass
    case swallow
    case fire(KeyBinding)
}

/// Só a tecla pressionada. Key up e a gravação ficam no Engine, porque dependem do estado anterior.
/// Brilho e playback da fileira F. Volume e mudo ficam de fora: o botão giratório do AULA F75
/// manda o mesmo sinal, e ele tem que continuar só mudando o volume.
func functionKeyCode(forMediaKey code: Int) -> UInt16? {
    switch code {
    case 3: return 122   // brilho −  → F1
    case 2: return 120   // brilho +  → F2
    case 22: return 96   // luz do teclado − → F5
    case 21: return 97   // luz do teclado + → F6
    case 18: return 98   // faixa anterior → F7
    case 16: return 100  // play → F8
    case 17: return 101  // próxima faixa → F9
    default: return nil
    }
}

func bindingMatchingMediaKey(_ code: Int, enabled: Bool, bindings: [KeyBinding]) -> KeyBinding? {
    guard enabled, let keyCode = functionKeyCode(forMediaKey: code) else { return nil }
    return bindings.first { binding in
        binding.enabled
            && binding.chord.keyCode == keyCode
            && !binding.chord.command && !binding.chord.option
            && !binding.chord.control && !binding.chord.shift
    }
}

func decisionForKeyDown(chord: KeyChord, isRepeat: Bool, enabled: Bool, bindings: [KeyBinding]) -> TapDecision {
    guard enabled else { return .pass }
    guard let binding = bindings.first(where: { $0.enabled && $0.chord == chord }) else { return .pass }
    if isRepeat { return .swallow }
    return .fire(binding)
}

func normalizeWebURL(_ raw: String) -> URL? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return nil }
    let lower = text.lowercased()
    if !lower.contains("://"), !lower.hasPrefix("mailto:") { text = "https://" + text }
    guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
    guard ["http", "https", "mailto"].contains(scheme) else { return nil }
    if scheme != "mailto", url.host == nil { return nil }
    return url
}

func isModifierKeyCode(_ keyCode: UInt16) -> Bool {
    [54, 55, 56, 57, 58, 59, 60, 61, 62, 63].contains(Int(keyCode))
}

enum KeyNames {
    static func name(_ keyCode: UInt16) -> String {
        if let special = specials[keyCode] { return special }
        if let character = baseCharacter(keyCode), !character.isEmpty { return character }
        return "Tecla \(keyCode)"
    }

    static func isFunctionKey(_ keyCode: UInt16) -> Bool {
        functionKeys.contains(keyCode)
    }

    private static let functionKeys: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        105, 107, 113, 106, 64, 79, 80, 90,
    ]

    private static let specials: [UInt16: String] = [
        36: "Return", 48: "Tab", 49: "Espaço", 51: "Apagar", 53: "Esc",
        76: "Enter", 117: "Apagar ⌦",
        115: "Home", 116: "PgUp", 119: "End", 121: "PgDn",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        72: "Volume +", 73: "Volume −", 74: "Mudo",
        65: "Num .", 67: "Num *", 69: "Num +", 71: "Num Clear", 75: "Num /", 78: "Num −", 81: "Num =",
    ]

    private static func baseCharacter(_ keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafePointer<UCKeyboardLayout>(OpaquePointer(bytes))
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let err = chars.withUnsafeMutableBufferPointer { buffer -> OSStatus in
            UCKeyTranslate(
                layout, keyCode, UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &dead, buffer.count, &length, buffer.baseAddress)
        }
        guard err == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: chars, count: length)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text.unicodeScalars.contains(where: { $0.value < 32 }) { return nil }
        return text.uppercased()
    }
}

struct ConfigFile: Codable {
    var version: Int = 1
    var enabled: Bool
    var bindings: [KeyBinding]
}

enum ConfigStore {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Teclas/config.json")
    }

    static func load() -> ConfigFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ConfigFile.self, from: data)
    }

    static func save(_ file: ConfigFile) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(file).write(to: url, options: .atomic)
    }
}

func installedApps() -> [AppRef] {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let roots = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
        home.appendingPathComponent("Applications", isDirectory: true),
    ]
    var seen = Set<String>()
    var apps: [AppRef] = []
    for root in roots {
        collectApps(at: root, depth: 0, into: &apps, seen: &seen)
    }
    apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    return apps
}

private func collectApps(at directory: URL, depth: Int, into apps: inout [AppRef], seen: inout Set<String>) {
    guard depth < 2,
          let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    else { return }
    for item in items {
        if item.pathExtension == "app" {
            let ref = AppRef(url: item)
            let key = ref.bundleID ?? ref.path
            if seen.insert(key).inserted { apps.append(ref) }
            continue
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
            collectApps(at: item, depth: depth + 1, into: &apps, seen: &seen)
        }
    }
}

func claudeApp() -> AppRef? {
    let url = URL(fileURLWithPath: "/Applications/Claude.app")
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    return AppRef(url: url)
}

func runSelfTest() -> Int32 {
    var failed = 0
    func check(_ name: String, _ ok: Bool) {
        if ok { return }
        failed += 1
        fputs("falhou: \(name)\n", stderr)
    }

    let f12 = KeyChord(keyCode: 111, command: false, option: false, control: false, shift: false)
    let other = KeyChord(keyCode: 0, command: false, option: false, control: false, shift: false)
    let binding = KeyBinding(id: UUID(), chord: f12, action: .openURL("https://example.com"), enabled: true)
    let disabled = KeyBinding(id: UUID(), chord: other, action: .openURL("https://example.com"), enabled: false)

    check("nome F12", KeyNames.name(111) == "F12")
    check("nome da tecla A", !KeyNames.name(0).isEmpty)
    check("rótulo com modificadores",
          KeyChord(keyCode: 111, command: true, option: true, control: true, shift: true).label == "⌃⌥⇧⌘F12")
    check("F12 não rouba digitação", !f12.grabsTyping)
    check("letra sem modificador rouba digitação", other.grabsTyping)
    check("dispara", decisionForKeyDown(chord: f12, isRepeat: false, enabled: true, bindings: [binding]) == .fire(binding))
    check("volume + não vira F12", functionKeyCode(forMediaKey: 0) == nil)
    check("volume − não vira F11", functionKeyCode(forMediaKey: 1) == nil)
    check("mudo não vira F10", functionKeyCode(forMediaKey: 7) == nil)
    check("volume não abre o atalho do F12", bindingMatchingMediaKey(0, enabled: true, bindings: [binding]) == nil)
    check("repetição só engole", decisionForKeyDown(chord: f12, isRepeat: true, enabled: true, bindings: [binding]) == .swallow)
    check("desligado deixa passar", decisionForKeyDown(chord: f12, isRepeat: false, enabled: false, bindings: [binding]) == .pass)
    check("tecla livre passa", decisionForKeyDown(chord: other, isRepeat: false, enabled: true, bindings: [binding]) == .pass)
    check("atalho desativado passa", decisionForKeyDown(chord: other, isRepeat: false, enabled: true, bindings: [disabled]) == .pass)

    let first = KeyBinding(id: UUID(), chord: f12, action: .openURL("https://a.example"), enabled: true)
    let second = KeyBinding(id: UUID(), chord: f12, action: .openURL("https://b.example"), enabled: true)
    check("o primeiro da lista ganha",
          decisionForKeyDown(chord: f12, isRepeat: false, enabled: true, bindings: [first, second]) == .fire(first))

    check("url ganha https", normalizeWebURL("claude.ai")?.absoluteString == "https://claude.ai")
    check("url inválida", normalizeWebURL("não é url") == nil)
    check("mailto", normalizeWebURL("mailto:a@b.com")?.scheme == "mailto")

    let file = ConfigFile(version: 1, enabled: true, bindings: [binding])
    let data = try? JSONEncoder().encode(file)
    let back = data.flatMap { try? JSONDecoder().decode(ConfigFile.self, from: $0) }
    check("json", back?.bindings == [binding] && back?.enabled == true)

    if failed == 0 {
        fputs("ok\n", stdout)
        return 0
    }
    return 1
}
