import AppKit
import Carbon

// Определение приложения, из которого пришла ссылка.
//
// Проверено экспериментально на macOS 27.2: событие GURL приходит, когда приложение
// уже запущено, и keyAddressAttr / keyOriginalAddressAttr содержат ProcessSerialNumber
// процесса-отправителя. Для живого GUI-приложения PSN декодируется в pid и bundle id.
// Если отправитель уже завершился (например, `open` из терминала), PSN остаётся,
// но GetProcessPID возвращает ошибку - тогда источник считается неизвестным.
// NSWorkspace.frontmostApplication использовать нельзя: в момент обработки он уже
// указывает на само Link Shift.

@_silgen_name("GetProcessPID")
private func silgenGetProcessPID(_ psn: UnsafePointer<ProcessSerialNumber>,
                                _ pid: UnsafeMutablePointer<pid_t>) -> OSStatus

enum SourceDetector {
    static func currentSource() -> SourceApp? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return nil }
        for keyword in [keyOriginalAddressAttr, keyAddressAttr] {
            guard let desc = event.attributeDescriptor(forKeyword: keyword) else { continue }
            if let source = source(from: desc) { return source }
        }
        return nil
    }

    private static func source(from desc: NSAppleEventDescriptor) -> SourceApp? {
        guard desc.descriptorType == typeProcessSerialNumber,
              let data = desc.data as Data?,
              data.count == MemoryLayout<ProcessSerialNumber>.size else { return nil }

        var psn = ProcessSerialNumber()
        (data as NSData).getBytes(&psn, length: data.count)
        var pid: pid_t = 0
        guard silgenGetProcessPID(&psn, &pid) == noErr, pid > 0 else { return nil }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }

        let rawBundle = app.bundleIdentifier
        let resolved = normalizeHelper(rawBundle)
        let name = app.localizedName ?? resolved.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { FileManager.default.displayName(atPath: $0.path) }
            ?? L10n.text("Неизвестно")

        let iconURL: URL?
        if let resolved, let known = NSWorkspace.shared.urlForApplication(withBundleIdentifier: resolved) {
            iconURL = known
        } else {
            iconURL = app.bundleURL
        }

        return SourceApp(bundleID: resolved, displayName: name, pid: pid, bundleURL: iconURL)
    }

    /// XPC/хелперы Chromium и Electron открывают ссылки от своего имени:
    /// com.google.Chrome.helper -> com.google.Chrome. Родительский бандл должен существовать.
    static func normalizeHelper(_ bundleID: String?) -> String? {
        guard let id = bundleID, !id.isEmpty else { return nil }
        if id.hasSuffix(".helper") || id.contains(".helper.") {
            let base = String(id.split(separator: ".helper").first ?? Substring(id))
            if !base.isEmpty, NSWorkspace.shared.urlForApplication(withBundleIdentifier: base) != nil {
                return base
            }
        }
        return id
    }
}
