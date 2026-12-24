import Foundation

// Проверки чистой логики правил. Собираются без AppKit:
// swiftc -O Sources/Localization.swift Sources/Models.swift Sources/RuleStorage.swift tests/rule-engine-tests.swift -o /tmp/rule-tests

final class Runner {
    var failures = 0
    var checks = 0

    func check(_ condition: Bool, _ message: String, line: Int = #line) {
        checks += 1
        if !condition {
            failures += 1
            print("FAIL [\(line)]: \(message)")
        }
    }

    func equal<T: Equatable>(_ a: T, _ b: T, _ message: String, line: Int = #line) {
        checks += 1
        if a != b {
            failures += 1
            print("FAIL [\(line)]: \(message) - получено \(a), ожидалось \(b)")
        }
    }

    func run() -> Int32 {
        // MARK: нормализация host
        equal(Rule.normalizeHost("https://Example.COM/path?q=1"), "example.com", "схема и путь отброшены")
        equal(Rule.normalizeHost("EXAMPLE.com."), "example.com", "точка в конце и регистр")
        equal(Rule.normalizeHost("http://user:pass@host.example.com:8080/x"), "host.example.com", "userinfo и порт")
        equal(Rule.normalizeHost("  example.com  "), "example.com", "пробелы")
        equal(Rule.normalizeHost("*"), "*", "звёздочка остаётся как есть")

        // MARK: матчинг
        let exact = Rule(host: "jira.company.com", destination: .browser("com.google.Chrome"))
        check(exact.matchesHost("JIRA.company.com"), "регистр не важен")
        check(exact.matchesHost("https://jira.company.com/browse/X-1"), "полный URL принимается")
        check(!exact.matchesHost("jira.company.com.evil.io"), "чужой домен не матчится")

        let wildcard = Rule(host: "*.company.com", destination: .browser("com.google.Chrome"))
        check(wildcard.matchesHost("jira.company.com"), "wildcard: поддомен")
        check(wildcard.matchesHost("company.com"), "wildcard: сам домен")
        check(!wildcard.matchesHost("evilcompany.com"), "wildcard: не суффикс")

        equal(Rule.normalizeHost("https://www.figma.com/file/X"), "figma.com", "www отброшен при нормализации")
        let figmaFromSlack = Rule(host: "figma.com", sourceBundleID: "com.tinyspeck.slackmacgap",
                                  sourceName: "Slack", destination: .browser("com.google.Chrome"))
        check(figmaFromSlack.matchesHost("www.figma.com"), "www-хост совпадает с правилом без www")
        check(figmaFromSlack.matchesHost("https://www.figma.com/file/abc?node-id=1-2"), "ссылка Figma из Slack")
        check(figmaFromSlack.matchesHost("figma.com"), "домен без www тоже совпадает")
        check(!figmaFromSlack.matchesHost("notfigma.com"), "похожий домен не совпадает")
        check(!figmaFromSlack.matchesHost("figma.com.evil.io"), "чужой поддомен не совпадает")
        let privateRule = Rule(host: "jira.company.com", pathPattern: "/projects/SecretBoard",
                               sourceBundleID: "com.tinyspeck.slackmacgap", sourceName: "Private App Name",
                               destination: .browser("com.google.Chrome"))
        equal(privateRule.logLabel, "jira.company.com из com.tinyspeck.slackmacgap",
              "журнал получает только сайт и Bundle ID источника")
        check(!privateRule.logLabel.contains("SecretBoard") && !privateRule.logLabel.contains("Private App Name"),
              "шаблон пути и отображаемое имя источника не попадают в журнал")

        let anySite = Rule(host: nil, sourceBundleID: "com.tinyspeck.slackmacgap",
                           sourceName: "Slack", destination: .browser("com.google.Chrome"))
        check(anySite.matchesHost("anything.example"), "правило без сайта матчит любой сайт")
        check(anySite.matchesSource(SourceApp(bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack", pid: 1)),
              "источник совпал")
        check(!anySite.matchesSource(SourceApp(bundleID: "com.linear", displayName: "Linear", pid: 2)),
              "другой источник не совпал")

        let singleSegmentPath = Rule(host: "linear.app", pathPattern: "team/issue/*",
                                     destination: .browser("com.google.Chrome"))
        equal(singleSegmentPath.pathPattern, "/team/issue/*", "шаблон пути нормализуется с начальным слэшем")
        check(singleSegmentPath.matchesPath("/team/issue/X-1"), "звёздочка совпадает с сегментом")
        check(!singleSegmentPath.matchesPath("/team/issue/team/X-1"), "одна звёздочка не пересекает слэш")
        let multiSegmentPath = Rule(host: "linear.app", pathPattern: "/projects/**",
                                    destination: .browser("com.google.Chrome"))
        check(multiSegmentPath.matchesPath("/projects/team/board/42"), "две звёздочки совпадают через слэши")
        check(!multiSegmentPath.matchesPath("/issues/team/42"), "шаблон пути проверяется от начала")

        // MARK: приоритеты
        let url = URL(string: "https://linear.app/team/issue/X-1")!
        let slackRule = Rule(host: nil, sourceBundleID: "com.tinyspeck.slackmacgap", sourceName: "Slack",
                             destination: .browser("com.google.Chrome"))
        let linearApp = Rule(host: "linear.app", destination: .application("com.linear", scheme: "linear"))
        let slack = SourceApp(bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack", pid: 1)

        if case .destination(let d, let rule) = RuleEngine.resolve(url: url, source: slack,
                                                                   rules: [slackRule, linearApp],
                                                                   fallbackBrowserBundleID: nil) {
            equal(d.bundleID, "com.linear", "правило сайта важнее правила источника")
            equal(rule?.id, linearApp.id, "сработало правило сайта")
        } else {
            check(false, "ожидалось правило сайта")
        }

        if case .destination(let d, _) = RuleEngine.resolve(url: URL(string: "https://example.com")!,
                                                            source: slack, rules: [slackRule],
                                                            fallbackBrowserBundleID: nil) {
            equal(d.bundleID, "com.google.Chrome", "правило источника без сайта работает для любого сайта")
        } else {
            check(false, "ожидалось правило источника")
        }

        let combined = Rule(host: "linear.app", sourceBundleID: "com.tinyspeck.slackmacgap",
                            sourceName: "Slack", destination: .browser("com.apple.Safari"))
        if case .destination(let d, _) = RuleEngine.resolve(url: url, source: slack,
                                                            rules: [slackRule, linearApp, combined],
                                                            fallbackBrowserBundleID: nil) {
            equal(d.bundleID, "com.apple.Safari", "сайт+источник важнее просто сайта")
        } else {
            check(false, "ожидалось комбинированное правило")
        }

        // fallback работает, когда правил нет
        if case .destination(let d, let rule) = RuleEngine.resolve(url: url, source: slack, rules: [],
                                                                   fallbackBrowserBundleID: "com.apple.Safari") {
            equal(d.bundleID, "com.apple.Safari", "без правил используется браузер по умолчанию")
            equal(rule, nil, "правило при этом не найдено")
        } else {
            check(false, "ожидался fallback-браузер")
        }
        equal(RuleEngine.resolve(url: url, source: nil, rules: [], fallbackBrowserBundleID: nil), .prompt,
              "без правил и без fallback - спросить")
        equal(RuleEngine.resolve(url: URL(string: "about:blank")!, source: nil, rules: [],
                                 fallbackBrowserBundleID: nil), .prompt,
              "URL без host - спросить")

        // MARK: режим для ссылок без правила
        let savedOperaGX = Settings(fallbackBrowserBundleID: "com.operasoftware.OperaGX")
        equal(RoutingPolicy.resolve(url: url, source: slack, rules: [], settings: savedOperaGX,
                                    selfBundleID: "io.github.nevermindby.LinkSwitch"), .prompt,
              "по умолчанию сохранённый браузер не используется: известное приложение получает выбор")
        equal(RoutingPolicy.resolve(url: url, source: nil, rules: [], settings: savedOperaGX,
                                    selfBundleID: "io.github.nevermindby.LinkSwitch"), .prompt,
              "неизвестный источник без правила тоже получает выбор")
        if case .destination(let destination, let rule) = RoutingPolicy.resolve(
            url: url, source: slack, rules: [slackRule], settings: savedOperaGX,
            selfBundleID: "io.github.nevermindby.LinkSwitch") {
            equal(destination.bundleID, "com.google.Chrome", "совпавшее правило важнее режима без правила")
            equal(rule?.id, slackRule.id, "в режиме «спрашивать» срабатывает сохранённое правило")
        } else {
            check(false, "ожидалось совпавшее правило")
        }
        var automatic = savedOperaGX
        automatic.unmatchedRuleBehavior = .openBrowser
        if case .destination(let destination, let rule) = RoutingPolicy.resolve(
            url: url, source: slack, rules: [], settings: automatic,
            selfBundleID: "io.github.nevermindby.LinkSwitch") {
            equal(destination.bundleID, "com.operasoftware.OperaGX", "автоматический режим использует выбранный браузер")
            equal(rule, nil, "автоматический маршрут не выдаёт себя за правило")
        } else {
            check(false, "ожидался автоматический маршрут в выбранный браузер")
        }
        var automaticWithoutBrowser = Settings(fallbackBrowserBundleID: nil,
                                               unmatchedRuleBehavior: .openBrowser)
        equal(RoutingPolicy.resolve(url: url, source: slack, rules: [], settings: automaticWithoutBrowser,
                                    selfBundleID: "io.github.nevermindby.LinkSwitch"), .prompt,
              "автоматический режим без браузера безопасно показывает выбор")
        automaticWithoutBrowser.fallbackBrowserBundleID = "io.github.nevermindby.LinkSwitch"
        equal(RoutingPolicy.resolve(url: url, source: slack, rules: [], settings: automaticWithoutBrowser,
                                    selfBundleID: "io.github.nevermindby.LinkSwitch"), .prompt,
              "автоматический режим не открывает ссылку повторно в самом Link Shift")

        // точный хост важнее шаблона при равной специфичности
        let wide = Rule(host: "*.company.com", destination: .browser("com.apple.Safari"),
                        createdAt: Date(timeIntervalSince1970: 1))
        let narrow = Rule(host: "jira.company.com", destination: .browser("com.google.Chrome"),
                          createdAt: Date(timeIntervalSince1970: 2))
        let picked = RuleEngine.pick(from: [wide, narrow])
        equal(picked?.id, narrow.id, "точный host важнее шаблона")

        let broadPathRule = Rule(host: "linear.app", sourceBundleID: slack.bundleID,
                                 destination: .browser("com.apple.Safari"))
        let scopedPathRule = Rule(host: "linear.app", pathPattern: "/team/issue/*",
                                  sourceBundleID: slack.bundleID,
                                  destination: .browser("org.mozilla.firefox"))
        if case .destination(let destination, let selected) = RuleEngine.resolve(
            url: URL(string: "https://linear.app/team/issue/X-1?view=compact#top")!,
            source: slack,
            rules: [broadPathRule, scopedPathRule],
            fallbackBrowserBundleID: nil) {
            equal(destination.bundleID, "org.mozilla.firefox", "путь сужает правило того же уровня")
            equal(selected?.id, scopedPathRule.id, "выбрано правило с подходящим путём")
        } else {
            check(false, "ожидалось правило с шаблоном пути")
        }

        // MARK: deep link
        let linearURL = URL(string: "https://linear.app/team/issue/X-1?x=1")!
        let deep = RuleEngine.deepLink(for: linearURL, destination: .application("com.linear", scheme: "linear"))
        equal(deep?.absoluteString, "linear://linear.app/team/issue/X-1?x=1", "linear.app превращается в linear://")
        equal(RuleEngine.deepLink(for: linearURL, destination: .browser("com.google.Chrome"))?.absoluteString,
              linearURL.absoluteString, "для браузера ссылка не меняется")
        equal(RuleEngine.deepLink(for: linearURL, destination: .application("com.linear", scheme: nil)), nil,
              "без схемы deep link не строится")

        // MARK: сериализация
        let rules = [slackRule, multiSegmentPath, linearApp]
        do {
            let data = try RuleStoreCoder.encode(rules)
            let decoded = try RuleStoreCoder.decode(data)
            equal(decoded?.count, 3, "v4 переживает перезапись")
            equal(decoded?.first?.destination, .browser("com.google.Chrome"), "браузер сохранён")
            equal(decoded?[1].pathPattern, "/projects/**", "шаблон пути сохраняется")
            equal(decoded?.last?.destination, .application("com.linear", scheme: "linear"), "приложение сохранено")
            equal(decoded?.first?.host, nil, "правило без сайта сохранено как nil")
        } catch {
            check(false, "сериализация v4 упала: \(error)")
        }

        let v3JSON = """
        {"version":3,"rules":[{"id":"22222222-2222-2222-2222-222222222222","host":"linear.app",
        "sourceBundleID":null,"sourceName":null,
        "destination":{"kind":"browser","bundleID":"com.apple.Safari"},
        "createdAt":"2026-12-03T19:54:23Z"}]}
        """
        do {
            let migrated = try RuleStoreCoder.decode(Data(v3JSON.utf8))
            equal(migrated?.count, 1, "v3 мигрирует в одно правило")
            equal(migrated?.first?.pathPattern, nil, "v3 правило мигрирует без ограничения пути")
        } catch {
            check(false, "миграция v3 упала: \(error)")
        }

        // миграция v2
        let v2JSON = """
        {"version":2,"rules":[{"id":"11111111-1111-1111-1111-111111111111","host":"jira.company.com",
        "sourceBundleID":"com.tinyspeck.slackmacgap","sourceName":"Slack",
        "browserBundleID":"com.apple.Safari","createdAt":"2026-12-03T19:54:23Z"}]}
        """
        do {
            let migrated = try RuleStoreCoder.decode(Data(v2JSON.utf8))
            equal(migrated?.count, 1, "v2 мигрирует в одно правило")
            equal(migrated?.first?.destination, .browser("com.apple.Safari"), "v2: браузер перенесён")
            equal(migrated?.first?.sourceBundleID, "com.tinyspeck.slackmacgap", "v2: источник перенесён")
        } catch {
            check(false, "миграция v2 упала: \(error)")
        }

        // миграция v1
        let legacyJSON = #"{"jira.company.com":"com.google.Chrome","github.com":"com.apple.Safari"}"#
        do {
            let migrated = try RuleStoreCoder.decode(Data(legacyJSON.utf8))
            equal(migrated?.count, 2, "v1 мигрирует в два правила")
            equal(migrated?.first?.sourceBundleID, nil, "у мигрированного правила нет источника")
            equal(migrated?.first?.destination.kind, .browser, "v1 всегда даёт браузер")
        } catch {
            check(false, "миграция v1 упала: \(error)")
        }

        let garbage = try? RuleStoreCoder.decode(Data("не json".utf8))
        equal(garbage, nil, "мусор не распознаётся")

        // MARK: файловые операции
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("linkswitch-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let dirA = root.appendingPathComponent("A", isDirectory: true)
        let dirB = root.appendingPathComponent("B", isDirectory: true)
        let dirC = root.appendingPathComponent("C", isDirectory: true)
        for dir in [dirA, dirB, dirC] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let storageA = RuleStorage(directory: dirA)
        storageA.add(host: "jira.company.com", sourceBundleID: nil, sourceName: nil,
                     destination: .browser("com.google.Chrome"))
        storageA.add(host: "jira.company.com", sourceBundleID: "com.tinyspeck.slackmacgap",
                     sourceName: "Slack", destination: .browser("com.apple.Safari"))
        equal(storageA.rules.count, 2, "два правила с одним host, но разным источником не схлопываются")

        storageA.add(host: "jira.company.com", sourceBundleID: nil, sourceName: nil,
                     destination: .browser("com.apple.Safari"))
        equal(storageA.rules.count, 2, "повторное правило с той же парой заменяет, а не добавляет")
        equal(storageA.rules.first { $0.sourceBundleID == nil }?.destination, .browser("com.apple.Safari"),
              "замена обновила цель")

        storageA.add(host: nil, sourceBundleID: "com.linear", sourceName: "Linear",
                     destination: .browser("com.google.Chrome"))
        let sourceOnly = storageA.rules.first { $0.host == nil }
        equal(sourceOnly?.sourceBundleID, "com.linear", "правило без сайта сохранено")

        equal(storageA.existingRule(host: "JIRA.company.com.", pathPattern: nil, sourceBundleID: nil)?.destination,
              .browser("com.apple.Safari"),
              "existingRule находит правило по нормализованному host и отдаёт текущую цель")
        equal(storageA.existingRule(host: "jira.company.com", pathPattern: "/other", sourceBundleID: nil), nil,
              "другой путь не считается дублем")
        equal(storageA.existingRule(host: "jira.company.com", pathPattern: nil, sourceBundleID: "com.linear"), nil,
              "другой источник не считается дублем")
        equal(storageA.existingRule(host: nil, pathPattern: nil, sourceBundleID: "com.linear")?.id,
              sourceOnly?.id,
              "правило без сайта находится как дубль по одному источнику")
        equal(storageA.existingRule(host: "нет-такого-сайта.example", pathPattern: nil, sourceBundleID: nil), nil,
              "незнакомый сайт дублем не считается")

        guard let editable = storageA.rules.first(where: { $0.host == "jira.company.com" && $0.sourceBundleID == nil }),
              let conflicting = storageA.rules.first(where: { $0.sourceBundleID == "com.tinyspeck.slackmacgap" }) else {
            check(false, "подготовлены правила для редактирования")
            return 1
        }
        let originalID = editable.id
        let originalCreatedAt = editable.createdAt
        check(storageA.update(id: editable.id,
                              host: "JIRA.company.com.",
                              pathPattern: "issue/**",
                              sourceBundleID: nil,
                              sourceName: nil,
                              destination: .browser("com.google.Chrome")),
              "правило редактируется")
        let updated = storageA.rules.first { $0.id == originalID }
        equal(updated?.host, "jira.company.com", "при редактировании host нормализуется")
        equal(updated?.pathPattern, "/issue/**", "при редактировании сохраняется путь")
        equal(updated?.id, originalID, "редактирование сохраняет id")
        equal(updated?.createdAt, originalCreatedAt, "редактирование сохраняет createdAt")
        check(!storageA.update(id: conflicting.id,
                               host: "jira.company.com",
                               pathPattern: "/issue/**",
                               sourceBundleID: nil,
                               sourceName: nil,
                               destination: .browser("com.apple.Safari")),
              "редактирование не перезаписывает существующий идентичный scope")

        let reloaded = RuleStorage(directory: dirA)
        equal(reloaded.rules.count, 3, "правила читаются с диска")

        let exportURL = root.appendingPathComponent("export.json")
        let storageB = RuleStorage(directory: dirB)
        do {
            try storageA.export(to: exportURL)
            equal(storageB.rules.count, 0, "новое хранилище пустое")
            let added = try storageB.importRules(from: exportURL)
            equal(added, 3, "импорт добавил три правила")
        } catch {
            check(false, "экспорт/импорт упали: \(error)")
        }

        // настройки переживают перезапись
        storageB.updateFallbackBrowser("com.apple.Safari")
        let reloadedB = RuleStorage(directory: dirB)
        equal(reloadedB.settings.fallbackBrowserBundleID, "com.apple.Safari", "браузер по умолчанию сохранён")
        equal(reloadedB.settings.unmatchedRuleBehavior, .ask, "старый файл без режима спрашивает по умолчанию")
        check(storageB.updateUnmatchedRuleBehavior(.openBrowser), "автоматический режим сохранён")
        let reloadedMode = RuleStorage(directory: dirB)
        equal(reloadedMode.settings.unmatchedRuleBehavior, .openBrowser, "режим переживает перезапуск")
        equal(reloadedMode.settings.fallbackBrowserBundleID, "com.apple.Safari",
              "смена режима не затирает выбранный браузер")
        let legacySettings = try? RuleStoreCoder.decodeSettings(
            Data(#"{"version":1,"settings":{"fallbackBrowserBundleID":"com.operasoftware.OperaGX","promptedSourceBundleIDs":["com.tdesktop.Telegram"]}}"#.utf8))
        equal(legacySettings?.unmatchedRuleBehavior, .ask, "прежние настройки с Opera GX переходят в режим «спрашивать»")
        equal(legacySettings?.fallbackBrowserBundleID, "com.operasoftware.OperaGX",
              "прежний браузер сохранён как значение для явного автоматического режима")

        // миграция старого файла на диске
        let legacyFile = dirC.appendingPathComponent("rules.json")
        try? Data(#"{"jira.company.com":"com.google.Chrome"}"#.utf8).write(to: legacyFile)
        let storageC = RuleStorage(directory: dirC)
        equal(storageC.rules.count, 1, "старый файл читается при старте")
        equal(storageC.rules.first?.destination, .browser("com.google.Chrome"), "браузер из старого файла сохранён")

        // Автоматически найденный браузер заполняет пустое значение, но не затирает выбор пользователя.
        let seedDir = root.appendingPathComponent("seed", isDirectory: true)
        let seedStorage = RuleStorage(directory: seedDir)
        check(seedStorage.seedFallbackBrowser("com.apple.Safari"), "первый системный браузер сохранён")
        check(seedStorage.updateFallbackBrowser("org.mozilla.firefox"), "пользователь выбрал другой запасной браузер")
        check(seedStorage.seedFallbackBrowser("com.google.Chrome"), "повторный автоматический выбор не ошибка")
        equal(seedStorage.settings.fallbackBrowserBundleID, "org.mozilla.firefox",
              "автоматический выбор не затирает явный запасной браузер")
        equal(RuleStorage(directory: seedDir).settings.fallbackBrowserBundleID, "org.mozilla.firefox",
              "явный запасной браузер переживает перезапуск")

        // Перенос данных из каталогов LinkSwitch в LinkShift.
        let oldSupport = root.appendingPathComponent("oldSupport", isDirectory: true)
        let newSupport = root.appendingPathComponent("newSupport", isDirectory: true)
        let oldLog = root.appendingPathComponent("oldLog/LinkSwitch.log")
        let newLog = root.appendingPathComponent("newLog/LinkShift.log")
        try? fm.createDirectory(at: oldSupport, withIntermediateDirectories: true)
        try? fm.createDirectory(at: oldLog.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("old-rules".utf8).write(to: oldSupport.appendingPathComponent("rules.json"))
        try? Data("old-settings".utf8).write(to: oldSupport.appendingPathComponent("settings.json"))
        try? Data("old-stats".utf8).write(to: oldSupport.appendingPathComponent("statistics.json"))
        try? Data("old-log".utf8).write(to: oldLog)
        StorageMigration.migrate(fileManager: fm, legacyDataDirectory: oldSupport, dataDirectory: newSupport,
                                 legacyLogURL: oldLog, logURL: newLog)
        equal(try? String(contentsOf: newSupport.appendingPathComponent("rules.json"), encoding: .utf8),
              "old-rules", "rules.json перенесён")
        equal(try? String(contentsOf: newSupport.appendingPathComponent("settings.json"), encoding: .utf8),
              "old-settings", "settings.json перенесён")
        check(!fm.fileExists(atPath: newSupport.appendingPathComponent("statistics.json").path),
              "удалённая статистика не переносится в новый каталог")
        equal(try? String(contentsOf: newLog, encoding: .utf8), "old-log", "журнал перенесён")
        equal(try? String(contentsOf: oldSupport.appendingPathComponent("rules.json"), encoding: .utf8),
              "old-rules", "старые правила остались резервной копией")

        try? Data("new-rules".utf8).write(to: newSupport.appendingPathComponent("rules.json"))
        try? fm.removeItem(at: newSupport.appendingPathComponent("settings.json"))
        StorageMigration.migrate(fileManager: fm, legacyDataDirectory: oldSupport, dataDirectory: newSupport,
                                 legacyLogURL: oldLog, logURL: newLog)
        equal(try? String(contentsOf: newSupport.appendingPathComponent("rules.json"), encoding: .utf8),
              "new-rules", "повторный запуск не перезаписывает новые данные")
        equal(try? String(contentsOf: newSupport.appendingPathComponent("settings.json"), encoding: .utf8),
              "old-settings", "недокопированный файл переносится при следующем запуске")
        equal(try? String(contentsOf: newLog, encoding: .utf8), "old-log", "существующий новый журнал не перезаписан")

        let emptyNew = root.appendingPathComponent("emptyNew", isDirectory: true)
        StorageMigration.migrate(fileManager: fm, legacyDataDirectory: root.appendingPathComponent("absent"),
                                 dataDirectory: emptyNew, legacyLogURL: root.appendingPathComponent("absent.log"),
                                 logURL: emptyNew.appendingPathComponent("LinkShift.log"))
        check(!fm.fileExists(atPath: emptyNew.path), "без старых данных пустые каталоги не создаются")

        print(failures == 0 ? "OK: \(checks) проверок пройдено" : "ПРОВАЛЕНО \(failures) из \(checks)")
        return failures == 0 ? 0 : 1
    }
}

@main
struct Tests {
    static func main() {
        exit(Runner().run())
    }
}
