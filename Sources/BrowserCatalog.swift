import AppKit

/// Браузеры, которые macOS считает установленными обработчиками http и https.
/// Список не ограничен встроенным перечнем: подходят Firefox Developer Edition,
/// Zen, Orion, Dia и любой другой браузер, зарегистрировавший URL-обработчик.
enum BrowserCatalog {
    private struct KnownName {
        let bundleID: String
        let name: String
    }

    /// Привычный порядок и локализованные названия для распространённых браузеров.
    private static let knownNames: [KnownName] = [
        KnownName(bundleID: "com.google.Chrome", name: "Google Chrome"),
        KnownName(bundleID: "com.apple.Safari", name: "Safari"),
        KnownName(bundleID: "org.mozilla.firefox", name: "Firefox"),
        KnownName(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge"),
        KnownName(bundleID: "com.brave.Browser", name: "Brave"),
        KnownName(bundleID: "company.thebrowser.Browser", name: "Arc"),
        KnownName(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi"),
        KnownName(bundleID: "com.operasoftware.Opera", name: "Opera"),
        KnownName(bundleID: "com.operasoftware.OperaGX", name: "Opera GX"),
        KnownName(bundleID: "ru.yandex.desktop.yandex-browser", name: L10n.text("Яндекс Браузер")),
        KnownName(bundleID: "org.chromium.Chromium", name: "Chromium")
    ]

    struct Browser: Hashable {
        let name: String
        let bundleID: String
        let appURL: URL
    }

    /// Установленные браузеры: сначала знакомые в привычном порядке, затем остальные по имени.
    static func installed() -> [Browser] {
        var urls: [URL] = []
        for scheme in ["http", "https"] {
            guard let probe = URL(string: "\(scheme)://example.com") else { continue }
            urls.append(contentsOf: NSWorkspace.shared.urlsForApplications(toOpen: probe))
        }
        return browsers(from: urls, excluding: Bundle.main.bundleIdentifier ?? AppIdentity.bundleID)
    }

    /// Выделено для проверки на временных .app: логика не зависит от рабочего стола.
    static func browsers(from applicationURLs: [URL], excluding excludedBundleID: String?) -> [Browser] {
        var seen = Set<String>()
        var result: [Browser] = []
        for url in applicationURLs where url.pathExtension == "app" {
            guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
                  identifier != excludedBundleID,
                  !identifier.hasPrefix("io.github.nevermindby.Link"),
                  seen.insert(identifier).inserted else { continue }
            let name = knownName(for: identifier)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            result.append(Browser(name: name, bundleID: identifier, appURL: url))
        }
        let order = Dictionary(uniqueKeysWithValues: knownNames.enumerated().map { ($1.bundleID, $0) })
        return result.sorted {
            let left = order[$0.bundleID] ?? Int.max
            let right = order[$1.bundleID] ?? Int.max
            if left != right { return left < right }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    static func browser(forBundleID id: String) -> Browser? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return Browser(name: displayName(forBundleID: id), bundleID: id, appURL: url)
    }

    static func displayName(forBundleID id: String) -> String {
        if let known = knownName(for: id) { return known }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
           let bundle = Bundle(url: url) {
            if let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !display.isEmpty {
                return display
            }
            let name = url.deletingPathExtension().lastPathComponent
            return name.isEmpty ? id : name
        }
        return id
    }

    static func icon(forBundleID id: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private static func knownName(for bundleID: String) -> String? {
        knownNames.first { $0.bundleID == bundleID }?.name
    }
}
