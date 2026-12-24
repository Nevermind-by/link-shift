import Foundation

enum RouteCheckOutcome: Equatable {
    case invalidURL
    case prompt
    case destination(name: String, kind: Destination.Kind, rule: String?, warning: String?)
}

/// Чистая проверка будущего маршрута: используется окном «Проверить ссылку»
/// и проверяется тестами без запуска окна и без открытия URL.
enum RouteCheckModel {
    static func evaluate(rawURL: String,
                         source: SourceApp?,
                         rules: [Rule],
                         settings: Settings,
                         selfBundleID: String) -> RouteCheckOutcome {
        guard let draft = LinkDraftParser.parse(rawURL) else { return .invalidURL }
        switch RoutingPolicy.resolve(url: draft.url, source: source, rules: rules,
                                     settings: settings, selfBundleID: selfBundleID) {
        case .prompt:
            return .prompt
        case .destination(let destination, let rule):
            let name = BrowserCatalog.displayName(forBundleID: destination.bundleID)
            var warning: String?
            if destination.kind == .application {
                if !AppIntegrations.isAvailable(destination) {
                    warning = L10n.text("Правило указывает на неподдерживаемое приложение. Link Shift предложит выбрать назначение.")
                }
            } else if destination.bundleID == selfBundleID || BrowserCatalog.browser(forBundleID: destination.bundleID) == nil {
                warning = L10n.text("Браузер назначения не найден. Link Shift покажет окно выбора.")
            }
            return .destination(name: name, kind: destination.kind, rule: rule.map(describe), warning: warning)
        }
    }

    static func describe(_ rule: Rule) -> String {
        let site = (rule.host ?? L10n.text("любой сайт")) + (rule.pathPattern ?? "")
        if let source = rule.sourceName ?? rule.sourceBundleID {
            return L10n.format("%@ из %@", site, source)
        }
        return site
    }
}
