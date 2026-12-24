import AppKit
import Foundation

// Проверки разбора ссылок, явных интеграций приложений, динамического каталога
// браузеров, предпросмотра маршрута и снимков правил для отмены изменений.
final class PolicyRunner {
    var failures = 0
    var checks = 0

    func check(_ condition: Bool, _ message: String, line: Int = #line) {
        checks += 1
        if !condition {
            failures += 1
            print("FAIL [\(line)]: \(message)")
        }
    }

    func equal<T: Equatable>(_ actual: T, _ expected: T, _ message: String, line: Int = #line) {
        checks += 1
        if actual != expected {
            failures += 1
            print("FAIL [\(line)]: \(message) - получено \(actual), ожидалось \(expected)")
        }
    }

    func run() -> Int32 {
        // MARK: разбор вставленной ссылки
        let parsed = LinkDraftParser.parse("  HTTPS://www.Figma.com/file/AbC?node=1#top  ")
        equal(parsed?.host, "figma.com", "регистр и www нормализованы")
        equal(parsed?.path, "/file/AbC", "путь извлечён без параметров и фрагмента")
        equal(parsed?.exactPathPattern, "/file/AbC", "точный путь предлагается только по запросу")
        equal(LinkDraftParser.parse("https://example.com")?.exactPathPattern, nil, "корень сайта означает любой путь")
        equal(LinkDraftParser.parse("https://example.com/")?.path, "/", "корневой путь сохраняется для предпросмотра")
        equal(LinkDraftParser.parse("ftp://example.com/a"), nil, "ftp отклонён")
        equal(LinkDraftParser.parse("example.com/a"), nil, "ссылка без схемы отклонена")
        equal(LinkDraftParser.parse("https:///a"), nil, "ссылка без домена отклонена")
        equal(LinkDraftParser.parse("https://*.example.com/a"), nil, "звёздочка в домене не становится правилом")
        equal(LinkDraftParser.parse("   "), nil, "пустая строка отклонена")

        // MARK: только проверенные интеграции
        let linear = Destination.application("com.linear", scheme: "linear")
        check(AppIntegrations.isSupported(linear), "Linear с проверенной схемой поддерживается")
        check(!AppIntegrations.isSupported(.application("com.linear", scheme: "https")), "чужая схема для Linear отклонена")
        check(!AppIntegrations.isSupported(.application("com.example.unknown", scheme: "unknown")),
              "приложение вне реестра не получает универсальную подстановку схемы")
        check(!AppIntegrations.isSupported(.browser("com.google.Chrome")), "браузер не считается интеграцией приложения")

        // MARK: динамическое обнаружение браузеров
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("link-shift-policy-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        func fakeApp(_ folder: String, _ name: String, _ bundleID: String) -> URL {
            let url = root.appendingPathComponent(folder + ".app", isDirectory: true)
            let contents = url.appendingPathComponent("Contents", isDirectory: true)
            try? fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleIdentifier": bundleID,
                "CFBundleName": name,
                "CFBundleDisplayName": name,
                "CFBundlePackageType": "APPL"
            ]
            (plist as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"), atomically: true)
            return url
        }
        let zeta = fakeApp("Zeta", "Zeta Browser", "com.example.Zeta")
        let alpha = fakeApp("Alpha", "Alpha Browser", "com.example.Alpha")
        let safari = fakeApp("SafariClone", "Safari", "com.apple.Safari")
        let duplicate = fakeApp("AlphaCopy", "Alpha Copy", "com.example.Alpha")
        let external = fakeApp("Self", "Link Shift", "io.github.nevermindby.LinkShift")
        let browserList = BrowserCatalog.browsers(from: [zeta, alpha, safari, duplicate, external],
                                                 excluding: "io.github.nevermindby.LinkShift")
        equal(browserList.map(\.bundleID), ["com.apple.Safari", "com.example.Alpha", "com.example.Zeta"],
              "незнакомые браузеры найдены, дубли отброшены, собственное приложение исключено")
        equal(browserList.first?.name, "Safari", "распространённому браузеру оставлено привычное имя")
        equal(browserList.first { $0.bundleID == "com.example.Zeta" }?.name, "Zeta Browser", "незнакомый браузер получил своё имя")

        // MARK: предпросмотр без открытия ссылки
        let browserRule = Rule(id: UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!,
                               host: "example.com", destination: .browser("com.apple.Safari"))
        let outcome = RouteCheckModel.evaluate(rawURL: "https://www.example.com/path?q=1", source: nil,
                                               rules: [browserRule],
                                               settings: Settings(fallbackBrowserBundleID: "org.mozilla.firefox"),
                                               selfBundleID: "io.github.nevermindby.LinkShift")
        equal(outcome, .destination(name: "Safari", kind: .browser, rule: "example.com", warning: nil),
              "предпросмотр показывает сработавшее правило и браузер")
        let savedOpera = Settings(fallbackBrowserBundleID: "com.operasoftware.OperaGX")
        equal(RouteCheckModel.evaluate(rawURL: "https://other.example/a", source: nil,
                                       rules: [browserRule], settings: savedOpera,
                                       selfBundleID: "io.github.nevermindby.LinkShift"), .prompt,
              "в режиме по умолчанию сохранённый запасной браузер не отменяет окно выбора")
        let knownSource = SourceApp(bundleID: "com.tdesktop.Telegram", displayName: "Telegram")
        equal(RouteCheckModel.evaluate(rawURL: "https://other.example/a", source: knownSource,
                                       rules: [browserRule], settings: savedOpera,
                                       selfBundleID: "io.github.nevermindby.LinkShift"), .prompt,
              "известное приложение без правила тоже получит окно выбора")
        let fallback = RouteCheckModel.evaluate(rawURL: "https://other.example/a", source: nil,
                                                rules: [browserRule],
                                                settings: Settings(fallbackBrowserBundleID: "com.apple.Safari",
                                                                   unmatchedRuleBehavior: .openBrowser),
                                                selfBundleID: "io.github.nevermindby.LinkShift")
        if case .destination(let name, _, let rule, let warning) = fallback {
            equal(name, "Safari", "в автоматическом режиме показан выбранный браузер без правила")
            equal(rule, nil, "запасной маршрут не выдаёт себя за правило")
            equal(warning, nil, "установленный запасной браузер доступен")
        } else {
            check(false, "ожидался маршрут в запасной браузер")
        }
        equal(RouteCheckModel.evaluate(rawURL: "not a url", source: nil, rules: [], settings: Settings.empty,
                                       selfBundleID: "self"), .invalidURL, "невалидная ссылка не открывает панель")
        equal(RouteCheckModel.evaluate(rawURL: "https://example.com", source: nil, rules: [],
                                       settings: Settings.empty, selfBundleID: "self"), .prompt,
              "без правила и без сохранённого браузера будет выбор")
        let unsupportedRule = Rule(host: "private.example",
                                   destination: .application("com.example.unknown", scheme: "unknown"))
        if case .destination(_, _, _, let warning) = RouteCheckModel.evaluate(
            rawURL: "https://private.example/open", source: nil, rules: [unsupportedRule],
            settings: Settings.empty, selfBundleID: "self") {
            check(warning != nil, "неподдерживаемое приложение даёт предупреждение, а не ложный успех")
        } else {
            check(false, "ожидалось предупреждение о приложении")
        }

        // MARK: снимок правила для отмены изменения
        let storage = RuleStorage(directory: root.appendingPathComponent("storage", isDirectory: true))
        let original = storage.add(host: "undo.example", sourceBundleID: nil, sourceName: nil,
                                   destination: .browser("com.apple.Safari"))!
        var edited = original
        edited.host = "changed.example"
        edited.destination = .browser("com.google.Chrome")
        check(storage.replace(edited), "изменённый снимок записан")
        check(storage.replace(original), "исходный снимок возвращён")
        equal(storage.rules.first?.id, original.id, "отмена сохраняет идентификатор")
        equal(storage.rules.first?.createdAt, original.createdAt, "отмена сохраняет время создания")
        equal(RuleStorage(directory: storage.directory).rules.first?.destination, original.destination,
              "отмена сохраняет цель на диске")

        print(failures == 0 ? "OK: \(checks) проверок маршрутизации и каталога" : "ПРОВАЛЕНО \(failures) из \(checks)")
        return failures == 0 ? 0 : 1
    }
}

@main
struct RoutingPolicyTests {
    static func main() {
        _ = NSApplication.shared
        exit(PolicyRunner().run())
    }
}
