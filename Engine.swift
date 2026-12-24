// Escuta o teclado e segura só as teclas configuradas.
// O tap precisa de Acessibilidade. Sem ela, o macOS não deixa apagar o evento.

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ServiceManagement

extension KeyChord {
    init(event: CGEvent) {
        let flags = event.flags
        self.init(
            keyCode: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
            command: flags.contains(.maskCommand),
            option: flags.contains(.maskAlternate),
            control: flags.contains(.maskControl),
            shift: flags.contains(.maskShift)
        )
    }
}

func teclasLog(_ message: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Teclas.log")
    let line = ISO8601DateFormatter().string(from: Date()) + " " + message + "\n"
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        if let data = line.data(using: .utf8) { try? handle.write(contentsOf: data) }
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
}

private func teclasTapCallback(
    _ proxy: CGEventTapProxy,
    _ type: CGEventType,
    _ event: CGEvent,
    _ refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let center = Unmanaged<HotkeyCenter>.fromOpaque(refcon).takeUnretainedValue()
    return center.handle(type: type, event: event)
}

final class HotkeyCenter {
    static let shared = HotkeyCenter()

    var onFire: ((KeyBinding) -> Void)?
    var onCaptureCancel: (() -> Void)?

    private let lock = NSLock()
    private var enabled = true
    private var bindings: [KeyBinding] = []
    private var capture: ((KeyChord) -> Void)?
    private var swallowUp: UInt16?
    private var tap: CFMachPort?

    func setEnabled(_ value: Bool) {
        lock.lock(); enabled = value; lock.unlock()
    }

    func setBindings(_ value: [KeyBinding]) {
        lock.lock(); bindings = value; lock.unlock()
    }

    /// A próxima tecla (que não seja só modificador) é entregue e não dispara atalho.
    func setCapture(_ handler: ((KeyChord) -> Void)?) {
        lock.lock()
        capture = handler
        lock.unlock()
    }

    var isCapturing: Bool {
        lock.lock(); defer { lock.unlock() }
        return capture != nil
    }

    /// Cria o tap se ainda não existe. Chamar na thread principal.
    @discardableResult
    func install() -> Bool {
        if tap != nil { return true }
        // 14 = evento de sistema (brilho, play). Volume do botão do F75 não entra aqui.
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << 14))
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: teclasTapCallback,
            userInfo: refcon
        ) else {
            teclasLog("tap não criado")
            return false
        }
        tap = created
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        teclasLog("tap ativo")
        return true
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            teclasLog("tap reativado")
            return Unmanaged.passUnretained(event)
        }
        if type.rawValue == 14 {
            return handleMedia(event)
        }
        guard type == .keyDown || type == .keyUp else { return Unmanaged.passUnretained(event) }

        let chord = KeyChord(event: event)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        lock.lock()
        let capturing = capture
        let master = enabled
        let list = bindings
        let pendingUp = swallowUp
        lock.unlock()

        if type == .keyUp {
            if pendingUp == chord.keyCode {
                lock.lock(); swallowUp = nil; lock.unlock()
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        if capturing != nil {
            if isModifierKeyCode(chord.keyCode) || isRepeat {
                return Unmanaged.passUnretained(event)
            }
            lock.lock()
            capture = nil
            swallowUp = chord.keyCode
            lock.unlock()
            let cancel = chord.keyCode == 53 && !chord.command && !chord.option && !chord.control && !chord.shift
            DispatchQueue.main.async {
                if cancel { self.onCaptureCancel?() }
                else { capturing?(chord) }
            }
            return nil
        }

        switch decisionForKeyDown(chord: chord, isRepeat: isRepeat, enabled: master, bindings: list) {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .swallow:
            lock.lock(); swallowUp = chord.keyCode; lock.unlock()
            return nil
        case .fire(let binding):
            lock.lock(); swallowUp = chord.keyCode; lock.unlock()
            DispatchQueue.main.async { self.onFire?(binding) }
            return nil
        }
    }

    /// Volume, brilho e playback. Segura o evento quando existe atalho para a tecla F correspondente.
    private func handleMedia(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let data = ns.data1
        let code = Int((data & 0xFFFF0000) >> 16)
        let flags = Int(data & 0xFFFF)
        let state = (flags & 0xFF00) >> 8
        let isRepeat = (flags & 0x1) != 0
        let isDown = state == 0x0A

        lock.lock()
        let capturing = capture
        let master = enabled
        let list = bindings
        lock.unlock()

        if capturing != nil, isDown, !isRepeat, let keyCode = functionKeyCode(forMediaKey: code) {
            let chord = KeyChord(keyCode: keyCode, command: false, option: false, control: false, shift: false)
            lock.lock(); capture = nil; lock.unlock()
            DispatchQueue.main.async { capturing?(chord) }
            return nil
        }

        guard let binding = bindingMatchingMediaKey(code, enabled: master, bindings: list) else {
            return Unmanaged.passUnretained(event)
        }
        if isDown && !isRepeat {
            teclasLog("mídia \(code) → \(binding.chord.label)")
            DispatchQueue.main.async { self.onFire?(binding) }
        }
        return nil
    }
}

enum ActionRunner {
    static func perform(_ action: KeyAction, report: @escaping (String) -> Void) {
        switch action {
        case .openApp(let app):
            open(app, report: report)
        case .toggleApp(let app):
            toggle(app, report: report)
        case .openURL(let raw):
            guard let url = normalizeWebURL(raw) else {
                report("Endereço inválido.")
                return
            }
            NSWorkspace.shared.open(url)
            report("Abriu \(url.absoluteString)")
        case .openFolder(let path):
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
                report("Pasta não encontrada.")
                return
            }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            report("Abriu a pasta.")
        }
    }

    private static func open(_ app: AppRef, report: @escaping (String) -> Void) {
        guard let url = app.resolvedURL() else {
            report("Não encontrei \(app.name).")
            teclasLog("app ausente: \(app.name) \(app.path)")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            DispatchQueue.main.async {
                if let error {
                    report(error.localizedDescription)
                    teclasLog("abrir \(app.name): \(error.localizedDescription)")
                }
            }
        }
        report("Abriu \(app.name).")
        teclasLog("ação: \(app.name)")
    }

    private static func toggle(_ app: AppRef, report: @escaping (String) -> Void) {
        let front = NSWorkspace.shared.frontmostApplication
        let sameID = app.bundleID != nil && front?.bundleIdentifier == app.bundleID
        let samePath = front?.bundleURL?.path == app.path || front?.bundleURL?.path == app.resolvedURL()?.path
        if front?.isActive == true, sameID || samePath {
            front?.hide()
            report("Escondeu \(app.name).")
            return
        }
        open(app, report: report)
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func setEnabled(_ on: Bool) throws {
        if on {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else if SMAppService.mainApp.status == .enabled {
            try SMAppService.mainApp.unregister()
        }
    }
}

enum PrivacySettings {
    static func open(_ anchor: String) {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_\(anchor)",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_\(anchor)",
        ]
        for text in candidates {
            if let url = URL(string: text) {
                NSWorkspace.shared.open(url)
                return
            }
        }
    }

    static func openKeyboard() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.keyboard",
        ]
        for text in candidates {
            if let url = URL(string: text) {
                NSWorkspace.shared.open(url)
                return
            }
        }
    }

    static func promptAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static var accessibilityGranted: Bool { AXIsProcessTrusted() }
}
