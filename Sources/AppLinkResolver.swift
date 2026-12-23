import AppKit

/// Каталог установленных приложений для выбора источника и назначения.
/// Поддержка маршрутизации в приложение задаётся отдельно в `AppIntegrations`.
enum AppLinkResolver {
    private static var appList: [(name: String, url: URL, bundleID: String)]?

    /// Приложения из /Applications и ~/Applications, включая вложенные папки
    /// вроде Setapp, но без самого Link Shift.
    static func allApplications() -> [(name: String, bundleID: String, url: URL)] {
        if appList == nil { appList = scanApplications() }
        return (appList ?? [])
            .map { (name: $0.name, bundleID: $0.bundleID, url: $0.url) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func scanApplications() -> [(name: String, url: URL, bundleID: String)] {
        let fm = FileManager.default
        let currentBundleID = Bundle.main.bundleIdentifier ?? AppIdentity.bundleID
        var roots = [URL(fileURLWithPath: "/Applications", isDirectory: true)]
        if let home = fm.urls(for: .applicationDirectory, in: .userDomainMask).first {
            roots.append(home)
        }
        var result: [(String, URL, String)] = []
        var seen = Set<String>()
        for root in roots {
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      id != currentBundleID, !id.hasPrefix("io.github.nevermindby.Link"),
                      seen.insert(id).inserted else { continue }
                result.append((url.deletingPathExtension().lastPathComponent, url, id))
            }
        }
        return result
    }
}
