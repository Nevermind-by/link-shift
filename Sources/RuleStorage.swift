import Foundation

/// Хранилище правил и настроек в Application Support/LinkShift.
final class RuleStorage {
    private(set) var rules: [Rule] = []
    private(set) var settings: Settings = .empty
    private(set) var rulesLoadError: String?
    private(set) var lastError: String?
    let directory: URL
    let fileURL: URL
    let settingsURL: URL
    private let logURL: URL
    private let logLoadErrors: Bool

    struct ImportSummary {
        let added: Int
        let replaced: Int
    }

    private struct RuleIdentity: Hashable {
        let host: String?
        let pathPattern: String?
        let sourceBundleID: String?

        init(_ rule: Rule) {
            host = rule.host
            pathPattern = rule.pathPattern
            sourceBundleID = rule.sourceBundleID
        }

        init(host: String?, pathPattern: String?, sourceBundleID: String?) {
            self.host = host
            self.pathPattern = pathPattern
            self.sourceBundleID = sourceBundleID
        }
    }

    init(directory override: URL? = nil, logLoadErrors: Bool = true) {
        self.logLoadErrors = logLoadErrors
        let support: URL
        if let override {
            support = override
        } else {
            StorageMigration.migrateLegacyDataIfNeeded()
            support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LinkShift", isDirectory: true)
        }
        directory = support
        fileURL = support.appendingPathComponent("rules.json")
        settingsURL = support.appendingPathComponent("settings.json")
        if override != nil {
            logURL = support.appendingPathComponent("LinkShift.log")
        } else {
            let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Logs", isDirectory: true)
            logURL = logs.appendingPathComponent("LinkShift.log")
        }
        load()
    }

    func load() {
        rulesLoadError = nil
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let data = try readBoundedData(from: fileURL, maximum: RuleStoreCoder.maximumFileBytes)
                guard let decoded = try RuleStoreCoder.decode(data) else { throw RuleStorageFailure.unreadableRules }
                rules = decoded
            } catch {
                rules = []
                rulesLoadError = L10n.format("Не удалось прочитать файл правил: %@", error.localizedDescription)
                if logLoadErrors {
                    log("\(rulesLoadError ?? L10n.text("Ошибка чтения правил")). \(L10n.text("Исходный файл сохранён без изменений."))")
                }
            }
        } else {
            rules = []
        }
        if let data = try? readBoundedData(from: settingsURL, maximum: RuleStoreCoder.maximumFileBytes),
           let decoded = try? RuleStoreCoder.decodeSettings(data) {
            settings = decoded
        } else {
            settings = .empty
        }
        lastError = nil
    }

    private func persistRules() throws {
        if rulesLoadError != nil { throw RuleStorageFailure.unreadableRules }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try RuleStoreCoder.encode(rules).write(to: fileURL, options: .atomic)
    }

    private func persistSettings() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try RuleStoreCoder.encodeSettings(settings).write(to: settingsURL, options: .atomic)
    }

    private func record(_ error: Error) {
        lastError = error.localizedDescription
        log("ошибка сохранения: \(lastError ?? "неизвестная ошибка")")
    }

    /// Правило с той же тройкой (сайт, путь, источник), если оно уже есть.
    /// Нужно редактору правил: там повтор не должен молча перезаписывать чужую запись.
    func existingRule(host: String?, pathPattern: String?, sourceBundleID: String?) -> Rule? {
        let normalized = host.map(Rule.normalizeHost)
        let normalizedPath = pathPattern.map(Rule.normalizePathPattern).flatMap { $0.isEmpty ? nil : $0 }
        let identity = RuleIdentity(host: normalized, pathPattern: normalizedPath, sourceBundleID: sourceBundleID)
        return rules.first { RuleIdentity($0) == identity }
    }

    /// Добавляет правило или обновляет правило с теми же host, path и source.
    @discardableResult
    func add(host: String?, sourceBundleID: String?, sourceName: String?,
             destination: Destination,
             pathPattern: String? = nil) -> Rule? {
        guard rulesLoadError == nil else { lastError = rulesLoadError; return nil }
        let previous = rules
        let normalized = host.map(Rule.normalizeHost)
        let normalizedPath = pathPattern.map(Rule.normalizePathPattern).flatMap { $0.isEmpty ? nil : $0 }
        let result: Rule
        if let index = rules.firstIndex(where: {
            RuleIdentity($0) == RuleIdentity(host: normalized, pathPattern: normalizedPath, sourceBundleID: sourceBundleID)
        }) {
            rules[index].destination = destination
            rules[index].sourceName = sourceName
            result = rules[index]
        } else {
            let rule = Rule(host: normalized, pathPattern: normalizedPath, sourceBundleID: sourceBundleID,
                            sourceName: sourceName, destination: destination)
            rules.append(rule)
            result = rule
        }
        do {
            try persistRules()
            lastError = nil
            return result
        } catch {
            rules = previous
            record(error)
            return nil
        }
    }

    /// Обновляет правило, сохраняя его идентификатор и время создания.
    @discardableResult
    func update(id: UUID,
                host: String?,
                pathPattern: String?,
                sourceBundleID: String?,
                sourceName: String?,
                destination: Destination) -> Bool {
        guard rulesLoadError == nil else { lastError = rulesLoadError; return false }
        guard let index = rules.firstIndex(where: { $0.id == id }) else {
            lastError = L10n.text("Правило больше не существует")
            return false
        }
        let normalizedHost = host.map(Rule.normalizeHost)
        let normalizedPath = pathPattern.map(Rule.normalizePathPattern).flatMap { $0.isEmpty ? nil : $0 }
        let identity = RuleIdentity(host: normalizedHost, pathPattern: normalizedPath, sourceBundleID: sourceBundleID)
        guard !rules.enumerated().contains(where: { $0.offset != index && RuleIdentity($0.element) == identity }) else {
            lastError = L10n.text("Уже есть правило с такими сайтом, путём и источником")
            return false
        }

        let previous = rules
        rules[index].host = normalizedHost
        rules[index].pathPattern = normalizedPath
        rules[index].sourceBundleID = sourceBundleID
        rules[index].sourceName = sourceName
        rules[index].destination = destination
        return saveRuleMutation(previous: previous)
    }

    /// Возвращает существующее правило к сохранённому снимку для отмены изменения.
    /// Идентификатор, время создания и позиция в цепочке приоритетов сохраняются.
    @discardableResult
    func replace(_ rule: Rule) -> Bool {
        guard rulesLoadError == nil else { lastError = rulesLoadError; return false }
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else {
            lastError = L10n.text("Правило больше не существует")
            return false
        }
        guard !rules.enumerated().contains(where: {
            $0.offset != index && RuleIdentity($0.element) == RuleIdentity(rule)
        }) else {
            lastError = L10n.text("Уже есть правило с такими сайтом, путём и источником")
            return false
        }
        let previous = rules
        rules[index] = rule
        return saveRuleMutation(previous: previous)
    }

    @discardableResult
    func remove(id: UUID) -> Bool {
        guard rulesLoadError == nil else { lastError = rulesLoadError; return false }
        let previous = rules
        rules.removeAll { $0.id == id }
        return saveRuleMutation(previous: previous)
    }

    /// Возвращает удалённое правило на прежнее место: идентификатор и порядок
    /// сохраняются, иначе отмена удаления меняла бы приоритет в цепочке правил.
    @discardableResult
    func restore(_ rule: Rule, at index: Int) -> Bool {
        guard rulesLoadError == nil else { lastError = rulesLoadError; return false }
        guard !rules.contains(where: { $0.id == rule.id || RuleIdentity($0) == RuleIdentity(rule) }) else {
            lastError = L10n.text("Правило уже есть")
            return false
        }
        let previous = rules
        rules.insert(rule, at: max(0, min(index, rules.count)))
        return saveRuleMutation(previous: previous)
    }

    @discardableResult
    func removeAll() -> Bool {
        guard rulesLoadError == nil else { lastError = rulesLoadError; return false }
        let previous = rules
        rules = []
        return saveRuleMutation(previous: previous)
    }

    private func saveRuleMutation(previous: [Rule]) -> Bool {
        do {
            try persistRules()
            lastError = nil
            return true
        } catch {
            rules = previous
            record(error)
            return false
        }
    }

    @discardableResult
    func updateFallbackBrowser(_ bundleID: String?) -> Bool {
        let previous = settings
        settings.fallbackBrowserBundleID = bundleID
        do {
            try persistSettings()
            lastError = nil
            return true
        } catch {
            settings = previous
            record(error)
            return false
        }
    }

    /// Автоматически запоминает системный браузер только при первом запуске.
    /// Явный выбор пользователя не перезаписывается при следующих запусках.
    @discardableResult
    func seedFallbackBrowser(_ bundleID: String) -> Bool {
        guard settings.fallbackBrowserBundleID == nil else { return true }
        return updateFallbackBrowser(bundleID)
    }

    @discardableResult
    func markPrompted(sourceBundleID: String?, appHost: String?) -> Bool {
        if let sourceBundleID { settings.promptedSourceBundleIDs.insert(sourceBundleID) }
        if let appHost { settings.promptedAppHosts.insert(Rule.normalizeHost(appHost)) }
        do {
            try persistSettings()
            lastError = nil
            return true
        } catch {
            // Сохраняем отметку в памяти до завершения процесса, чтобы не повторять диалог.
            record(error)
            return false
        }
    }

    func export(to url: URL) throws {
        guard rulesLoadError == nil else { throw RuleStorageFailure.unreadableRules }
        try RuleStoreCoder.encode(rules).write(to: url, options: .atomic)
    }

    func importPreview(from url: URL) throws -> ImportSummary {
        guard rulesLoadError == nil else { throw RuleStorageFailure.unreadableRules }
        let incoming = try readRules(from: url)
        var keys = Set(rules.map(RuleIdentity.init))
        var added = 0
        var replaced = 0
        for rule in incoming {
            let key = RuleIdentity(rule)
            if keys.contains(key) { replaced += 1 } else { added += 1; keys.insert(key) }
        }
        return ImportSummary(added: added, replaced: replaced)
    }

    /// Импорт заменяет совпадения по (host, path, source), добавляя новые правила.
    @discardableResult
    func importRules(from url: URL) throws -> Int {
        try importRulesWithSummary(from: url).added
    }

    @discardableResult
    func importRulesWithSummary(from url: URL) throws -> ImportSummary {
        guard rulesLoadError == nil else { throw RuleStorageFailure.unreadableRules }
        let incoming = try readRules(from: url)
        let previous = rules
        var added = 0
        var replaced = 0
        for rule in incoming {
            if let index = rules.firstIndex(where: { RuleIdentity($0) == RuleIdentity(rule) }) {
                rules[index].destination = rule.destination
                rules[index].sourceName = rule.sourceName
                replaced += 1
            } else {
                rules.append(rule)
                added += 1
            }
        }
        do {
            try persistRules()
            lastError = nil
        } catch {
            rules = previous
            record(error)
            throw error
        }
        return ImportSummary(added: added, replaced: replaced)
    }

    private func readRules(from url: URL) throws -> [Rule] {
        let data = try readBoundedData(from: url, maximum: RuleStoreCoder.maximumFileBytes)
        guard let incoming = try RuleStoreCoder.decode(data) else {
            throw NSError(domain: "Link Shift", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл не похож на файл правил Link Shift")])
        }
        return incoming
    }

    private func readBoundedData(from url: URL, maximum: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximum + 1) ?? Data()
        guard data.count <= maximum else {
            throw NSError(domain: "Link Shift", code: 8,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл превышает допустимый размер")])
        }
        return data
    }

    // MARK: - Лог

    private func rotateLogIfNeeded() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
              let size = attrs[.size] as? Int, size > 1_000_000,
              let handle = try? FileHandle(forReadingFrom: logURL) else { return }
        defer { try? handle.close() }
        do {
            let end = try handle.seekToEnd()
            let offset = end > 200_000 ? end - 200_000 : 0
            try handle.seek(toOffset: offset)
            guard let tail = try handle.readToEnd() else { return }
            try tail.write(to: logURL, options: .atomic)
        } catch {
            return
        }
    }

    func log(_ message: String) {
        rotateLogIfNeeded()
        let formatter = ISO8601DateFormatter()
        let line = "\(formatter.string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logURL)
        }
    }
}

private enum RuleStorageFailure: LocalizedError {
    case unreadableRules
    var errorDescription: String? {
        L10n.text("Файл правил не удалось прочитать. Он сохранён без изменений; исправьте или переместите rules.json и перезапустите Link Shift.")
    }
}
