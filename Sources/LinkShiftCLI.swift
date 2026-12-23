import AppKit
import Foundation

/// CLI-команды выполняются до создания NSApplication и не запускают обработчик ссылок.
enum LinkShiftCLI {
    private static let usage = L10n.text("Использование: Link Shift --explain <url> [--source <bundle-id>]")

    static func run(_ arguments: [String]) -> Int32 {
        if arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            print(L10n.text("Показывает выбранное правило и цель, не открывая ссылку."))
            return 0
        }
        guard arguments.first == "--explain" else {
            fputs("\(L10n.text("Неизвестная команда.")) \(usage)\n", stderr)
            return 2
        }
        guard arguments.count >= 2 else {
            fputs("\(L10n.text("Не указан URL.")) \(usage)\n", stderr)
            return 2
        }

        let rawURL = arguments[1]
        var sourceID: String?
        var index = 2
        while index < arguments.count {
            guard arguments[index] == "--source",
                  index + 1 < arguments.count,
                  sourceID == nil else {
                fputs("\(L10n.text("Некорректные аргументы.")) \(usage)\n", stderr)
                return 2
            }
            sourceID = arguments[index + 1]
            index += 2
        }

        guard let url = URL(string: rawURL),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty else {
            fputs("\(L10n.text("Ожидается абсолютный URL с http или https и доменом."))\n", stderr)
            return 2
        }

        let storage = RuleStorage(logLoadErrors: false)
        if let loadError = storage.rulesLoadError {
            fputs("\(L10n.format("Ошибка: %@", loadError))\n", stderr)
            return 1
        }

        let source = sourceID.map {
            SourceApp(bundleID: $0, displayName: $0, pid: nil, bundleURL: nil)
        }
        let selfBundleID = Bundle.main.bundleIdentifier ?? AppIdentity.bundleID
        let fallback = storage.settings.fallbackBrowserBundleID == selfBundleID
            ? nil
            : storage.settings.fallbackBrowserBundleID
        let resolution = RuleEngine.resolve(url: url,
                                            source: source,
                                            rules: storage.rules,
                                            fallbackBrowserBundleID: fallback)

        print(L10n.format("URL: %@://%@", url.scheme ?? "https", host))
        print(L10n.format("Источник: %@", sourceID ?? L10n.text("не задан; правила источника не учитываются")))
        switch resolution {
        case .prompt:
            print(L10n.text("Правило: не найдено"))
            print(L10n.text("Результат: Link Shift покажет панель выбора; браузер по умолчанию не сохранён."))
        case .destination(let destination, let rule):
            if let rule {
                print(L10n.format("Правило: %@", describe(rule)))
            } else {
                print(L10n.text("Правило: правило по умолчанию"))
            }
            print(L10n.format("Цель: %@ %@", L10n.text(destination.kind == .application ? "приложение" : "браузер"), destination.bundleID))
            if destination.kind == .application {
                if AppIntegrations.isAvailable(destination),
                   let deepLink = RuleEngine.deepLink(for: url, destination: destination) {
                    print(L10n.format("Deep link: %@://%@; путь и параметры сохраняются", deepLink.scheme ?? L10n.text("схема не задана"), host))
                } else if AppIntegrations.isSupported(destination) {
                    print(L10n.text("Предупреждение: проверенная интеграция приложения не установлена. Обычный запуск предложит выбрать приложение."))
                } else {
                    print(L10n.text("Предупреждение: приложение не поддерживается для открытия ссылок. Обычный запуск предложит выбрать приложение."))
                }
            }
            if rule == nil && shouldPromptForFirstUse(sourceID: sourceID, rules: storage.rules, settings: storage.settings) {
                print(L10n.text("Примечание: обычный запуск может показать панель при первом обращении."))
            }
        }
        return 0
    }

    private static func shouldPromptForFirstUse(sourceID: String?,
                                                rules: [Rule],
                                                settings: Settings) -> Bool {
        if let sourceID {
            let hasCatchAll = rules.contains { $0.sourceBundleID == sourceID && $0.host == nil && $0.pathPattern == nil }
            if !hasCatchAll && !settings.promptedSourceBundleIDs.contains(sourceID) {
                return true
            }
        }
        return false
    }

    private static func describe(_ rule: Rule) -> String {
        let host = (rule.host ?? L10n.text("любой сайт")) + (rule.pathPattern ?? "")
        let source = rule.sourceName ?? rule.sourceBundleID
        return source.map { L10n.format("%@ из %@", host, $0) } ?? host
    }
}
