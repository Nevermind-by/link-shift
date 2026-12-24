import Foundation

// MARK: - Источник

/// Приложение, которое открыло ссылку.
/// bundleID может быть nil, если отправителя не удалось определить или
/// у процесса нет бандла (CLI-утилита, helper Chromium).
struct SourceApp: Codable, Hashable {
    var bundleID: String?
    var displayName: String
    var pid: pid_t?
    var bundleURL: URL?

    var isKnown: Bool { bundleID != nil }
}

// MARK: - Цель

/// Куда открывать: браузер или приложение.
/// Для приложения urlScheme - схема для deep link (linear://, notion://).
struct Destination: Codable, Hashable {
    enum Kind: String, Codable {
        case browser
        case application
    }

    var kind: Kind
    var bundleID: String
    var urlScheme: String?

    static func browser(_ bundleID: String) -> Destination {
        Destination(kind: .browser, bundleID: bundleID, urlScheme: nil)
    }

    static func application(_ bundleID: String, scheme: String?) -> Destination {
        Destination(kind: .application, bundleID: bundleID, urlScheme: scheme)
    }
}

// MARK: - Правило

/// Правило маршрутизации.
/// host == nil означает «любой сайт», sourceBundleID == nil означает «любое приложение».
/// host может быть суффиксным шаблоном вида "*.example.com".
struct Rule: Codable, Hashable, Identifiable {
    private static let pathRegexCache = NSCache<NSString, NSRegularExpression>()

    var id: UUID
    var host: String?
    var pathPattern: String?
    var sourceBundleID: String?
    var sourceName: String?
    var destination: Destination
    var createdAt: Date

    init(id: UUID = UUID(),
         host: String?,
         pathPattern: String? = nil,
         sourceBundleID: String? = nil,
         sourceName: String? = nil,
         destination: Destination,
         createdAt: Date = Date()) {
        self.id = id
        self.host = host.map(Rule.normalizeHost)
        self.pathPattern = pathPattern.map(Rule.normalizePathPattern).flatMap { $0.isEmpty ? nil : $0 }
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.destination = destination
        self.createdAt = createdAt
    }

    /// hostname приводится к нижнему регистру, без схемы, пути, порта и точки в конце.
    /// Ведущий `www.` отбрасывается: для правил это тот же сайт, что и домен без `www`.
    static func normalizeHost(_ raw: String) -> String {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h == "*" { return h }
        if let schemeRange = h.range(of: "://") {
            h = String(h[schemeRange.upperBound...])
        }
        if let slash = h.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            h = String(h[..<slash])
        }
        if let userinfo = h.lastIndex(of: "@") {
            h = String(h[h.index(after: userinfo)...])
        }
        if let colon = h.firstIndex(of: ":") {
            h = String(h[..<colon])
        }
        while h.hasSuffix(".") { h.removeLast() }
        if h.hasPrefix("www."), h.count > 4 { h = String(h.dropFirst(4)) }
        return h
    }

    /// Шаблон пути всегда начинается с `/`; пустой шаблон означает отсутствие ограничения.
    static func normalizePathPattern(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
    }

    /// `*` совпадает внутри одного сегмента, `**` может пересекать `/`.
    func matchesPath(_ rawPath: String) -> Bool {
        guard let pathPattern, !pathPattern.isEmpty else { return true }
        let path = rawPath.isEmpty ? "/" : rawPath
        guard let matcher = Self.pathRegex(for: pathPattern) else { return false }
        let range = NSRange(path.startIndex..., in: path)
        return matcher.firstMatch(in: path, range: range) != nil
    }

    private static func pathRegex(for pattern: String) -> NSRegularExpression? {
        let key = pattern as NSString
        if let cached = pathRegexCache.object(forKey: key) { return cached }
        var regex = "^"
        let chars = Array(pattern)
        var index = 0
        while index < chars.count {
            if chars[index] == "*" {
                if index + 1 < chars.count && chars[index + 1] == "*" {
                    regex += ".*"
                    index += 2
                } else {
                    regex += "[^/]*"
                    index += 1
                }
            } else {
                regex += NSRegularExpression.escapedPattern(for: String(chars[index]))
                index += 1
            }
        }
        regex += "$"
        guard let matcher = try? NSRegularExpression(pattern: regex) else { return nil }
        pathRegexCache.setObject(matcher, forKey: key)
        return matcher
    }

    var pathLiteralCount: Int {
        (pathPattern ?? "").filter { $0 != "*" }.count
    }

    var hasPathPattern: Bool { pathPattern?.isEmpty == false }

    /// Описание для журнала: без шаблона пути и отображаемого имени источника.
    var logLabel: String {
        let site = host ?? L10n.text("любой сайт")
        if let sourceBundleID { return "\(site) из \(sourceBundleID)" }
        return site
    }

    /// nil host - правило для любого сайта. Иначе точное совпадение или суффиксный шаблон.
    func matchesHost(_ rawHost: String) -> Bool {
        guard let rawPattern = host else { return true }
        // Шаблон из rules.json нормализуется на месте: в старых файлах мог
        // сохраниться `www.example.com`, и он должен совпадать с `example.com`.
        let pattern = Rule.normalizeHost(rawPattern)
        if pattern == "*" { return true }
        let h = Rule.normalizeHost(rawHost)
        if pattern == h { return true }
        if pattern.hasPrefix("*.") {
            let suffix = String(pattern.dropFirst(2))
            return h == suffix || h.hasSuffix("." + suffix)
        }
        return false
    }

    func matchesSource(_ source: SourceApp?) -> Bool {
        guard let pattern = sourceBundleID else { return true }
        return source?.bundleID == pattern
    }

    /// Вес правила: больше - специфичнее.
    var specificity: Int {
        var score = 0
        if host != nil { score += 2 }
        if sourceBundleID != nil { score += 1 }
        return score
    }

    var isWildcardHost: Bool {
        guard let host else { return false }
        return host == "*" || host.hasPrefix("*.")
    }
}

// MARK: - Хранилище

struct RuleStoreFile: Codable {
    var version: Int
    var rules: [Rule]

    static let currentVersion = 4
}

/// Что делать со ссылкой, для которой не нашлось ни одного правила.
enum UnmatchedRuleBehavior: String, Codable, Equatable {
    /// Показать окно выбора. Это поведение по умолчанию, в том числе для старых файлов настроек.
    case ask
    /// Сразу открыть в явно выбранном браузере для ссылок без правила.
    case openBrowser
}

/// Настройки приложения, лежат рядом с правилами.
struct Settings: Codable, Equatable {
    /// Браузер для автоматического режима, когда правило не найдено.
    /// Может быть запомнен заранее, но без режима openBrowser не используется.
    var fallbackBrowserBundleID: String?
    var unmatchedRuleBehavior: UnmatchedRuleBehavior = .ask

    static let empty = Settings(fallbackBrowserBundleID: nil)

    private enum CodingKeys: String, CodingKey {
        case fallbackBrowserBundleID, unmatchedRuleBehavior
    }

    init(fallbackBrowserBundleID: String?,
         unmatchedRuleBehavior: UnmatchedRuleBehavior = .ask) {
        self.fallbackBrowserBundleID = fallbackBrowserBundleID
        self.unmatchedRuleBehavior = unmatchedRuleBehavior
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fallbackBrowserBundleID = try values.decodeIfPresent(String.self, forKey: .fallbackBrowserBundleID)
        // Старые файлы не содержат режим. Неизвестное значение не должно
        // сбрасывать остальные настройки: безопаснее спросить пользователя.
        unmatchedRuleBehavior = (try? values.decodeIfPresent(UnmatchedRuleBehavior.self,
                                                              forKey: .unmatchedRuleBehavior)) ?? .ask
    }
}

struct SettingsFile: Codable {
    var version: Int
    var settings: Settings

    static let currentVersion = 1
}

enum RuleStoreCoder {
    static let maximumFileBytes = 5 * 1024 * 1024
    private static let maximumRuleCount = 10_000
    private static let maximumFieldLength = 2_048

    /// Разбор файла: v4, v3, v2 (host + browserBundleID), затем v1 ([host: browser]).
    static func decode(_ data: Data) throws -> [Rule]? {
        guard data.count <= maximumFileBytes else {
            throw NSError(domain: "Link Shift", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл правил превышает допустимый размер")])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file = try? decoder.decode(RuleStoreFile.self, from: data),
           file.version == RuleStoreFile.currentVersion {
            return try validate(file.rules)
        }
        if let v3 = try? decoder.decode(RuleStoreFile.self, from: data), v3.version == 3 {
            return try validate(v3.rules)
        }
        if let v2 = try? decoder.decode(V2File.self, from: data),
           (v2.version == nil || v2.version == 2) {
            return try validate(v2.rules.map {
                Rule(host: $0.host,
                     sourceBundleID: $0.sourceBundleID,
                     sourceName: $0.sourceName,
                     destination: .browser($0.browserBundleID),
                     createdAt: $0.createdAt ?? Date())
            })
        }
        if let legacy = try? JSONDecoder().decode([String: String].self, from: data) {
            return try validate(legacy
                .sorted { $0.key < $1.key }
                .map { Rule(host: $0.key, destination: .browser($0.value)) })
        }
        return nil
    }

    static func encode(_ rules: [Rule]) throws -> Data {
        _ = try validate(rules)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(RuleStoreFile(version: RuleStoreFile.currentVersion, rules: rules))
        guard data.count <= maximumFileBytes else {
            throw NSError(domain: "Link Shift", code: 9,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл правил превышает допустимый размер")])
        }
        return data
    }

    static func decodeSettings(_ data: Data) throws -> Settings? {
        guard data.count <= maximumFileBytes else {
            throw NSError(domain: "Link Shift", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл настроек превышает допустимый размер")])
        }
        if let file = try? JSONDecoder().decode(SettingsFile.self, from: data),
           file.version == SettingsFile.currentVersion {
            return file.settings
        }
        return nil
    }

    static func encodeSettings(_ settings: Settings) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(SettingsFile(version: SettingsFile.currentVersion, settings: settings))
        guard data.count <= maximumFileBytes else {
            throw NSError(domain: "Link Shift", code: 10,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл настроек превышает допустимый размер")])
        }
        return data
    }

    private static func validate(_ rules: [Rule]) throws -> [Rule] {
        guard rules.count <= maximumRuleCount else {
            throw NSError(domain: "Link Shift", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: L10n.text("Слишком много правил в файле")])
        }
        var ids = Set<UUID>()
        for rule in rules {
            guard ids.insert(rule.id).inserted,
                  validText(rule.host, maximum: maximumFieldLength),
                  validText(rule.pathPattern, maximum: maximumFieldLength),
                  validText(rule.sourceBundleID, maximum: 512),
                  validText(rule.sourceName, maximum: maximumFieldLength),
                  validBundleID(rule.destination.bundleID) else {
                throw NSError(domain: "Link Shift", code: 5,
                              userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл содержит некорректное правило")])
            }
            if rule.destination.kind == .application,
               let scheme = rule.destination.urlScheme,
               !validScheme(scheme) {
                throw NSError(domain: "Link Shift", code: 6,
                              userInfo: [NSLocalizedDescriptionKey: L10n.text("Файл содержит некорректную URL-схему")])
            }
            if rule.destination.kind == .browser, rule.destination.urlScheme != nil {
                throw NSError(domain: "Link Shift", code: 7,
                              userInfo: [NSLocalizedDescriptionKey: L10n.text("У правила браузера не должно быть URL-схемы приложения")])
            }
        }
        return rules
    }

    private static func validText(_ value: String?, maximum: Int) -> Bool {
        guard let value else { return true }
        return value.count <= maximum && !value.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
    }

    private static func validBundleID(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 512 else { return false }
        return value.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_").contains($0)
        }
    }

    private static func validScheme(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first,
              CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ").contains(first) else {
            return false
        }
        return value.unicodeScalars.dropFirst().allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+.-").contains($0)
        }
    }

    /// Формат второй версии: только браузер как цель.
    private struct V2File: Decodable {
        var version: Int?
        var rules: [V2Rule]
    }

    private struct V2Rule: Decodable {
        var id: UUID?
        var host: String
        var sourceBundleID: String?
        var sourceName: String?
        var browserBundleID: String
        var createdAt: Date?

        enum CodingKeys: String, CodingKey {
            case id, host, sourceBundleID, sourceName, browserBundleID, createdAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id)
            host = try c.decode(String.self, forKey: .host)
            sourceBundleID = try c.decodeIfPresent(String.self, forKey: .sourceBundleID)
            sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName)
            browserBundleID = try c.decode(String.self, forKey: .browserBundleID)
            createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        }
    }
}

// MARK: - Резолв

/// Чистая логика выбора цели. Без AppKit, чтобы её можно было тестировать.
enum RuleEngine {
    enum Resolution: Equatable {
        case destination(Destination, rule: Rule?)
        case prompt
    }

    /// Приоритет: host+source > host > source > общее правило.
    /// В одной такой группе выигрывают путь, более буквальный шаблон, точный host и раннее правило.
    static func resolve(url: URL,
                        source: SourceApp?,
                        rules: [Rule],
                        fallbackBrowserBundleID: String?) -> Resolution {
        guard let rawHost = url.host, !rawHost.isEmpty else {
            return fallback(fallbackBrowserBundleID)
        }

        var best: Rule?
        for rule in rules where rule.matchesHost(rawHost)
            && rule.matchesPath(url.path)
            && rule.matchesSource(source) {
            if let current = best {
                if isPreferred(rule, over: current) { best = rule }
            } else {
                best = rule
            }
        }
        guard let best else {
            return fallback(fallbackBrowserBundleID)
        }
        return .destination(best.destination, rule: best)
    }

    private static func fallback(_ bundleID: String?) -> Resolution {
        guard let bundleID, !bundleID.isEmpty else { return .prompt }
        return .destination(.browser(bundleID), rule: nil)
    }

    static func pick(from rules: [Rule]) -> Rule? {
        var best: Rule?
        for rule in rules {
            if let current = best {
                if isPreferred(rule, over: current) { best = rule }
            } else {
                best = rule
            }
        }
        return best
    }

    private static func isPreferred(_ lhs: Rule, over rhs: Rule) -> Bool {
        if lhs.specificity != rhs.specificity { return lhs.specificity > rhs.specificity }
        if lhs.hasPathPattern != rhs.hasPathPattern { return lhs.hasPathPattern }
        if lhs.pathLiteralCount != rhs.pathLiteralCount { return lhs.pathLiteralCount > rhs.pathLiteralCount }
        if lhs.isWildcardHost != rhs.isWildcardHost { return !lhs.isWildcardHost }
        return lhs.createdAt < rhs.createdAt
    }

    /// Преобразование ссылки в deep link приложения: linear.app -> linear://linear.app/...
    static func deepLink(for url: URL, destination: Destination) -> URL? {
        guard destination.kind == .application else { return url }
        guard let scheme = destination.urlScheme, !scheme.isEmpty else { return nil }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = scheme
        return components.url
    }
}

/// Единое правило для ссылок без совпавшего правила.
/// Приложение, предпросмотр и CLI обязаны спрашивать эту политику, а не
/// использовать сохранённый браузер напрямую.
enum RoutingPolicy {
    static func resolve(url: URL,
                        source: SourceApp?,
                        rules: [Rule],
                        settings: Settings,
                        selfBundleID: String) -> RuleEngine.Resolution {
        let fallback: String?
        if settings.unmatchedRuleBehavior == .openBrowser,
           let saved = settings.fallbackBrowserBundleID,
           saved != selfBundleID {
            fallback = saved
        } else {
            fallback = nil
        }
        return RuleEngine.resolve(url: url, source: source, rules: rules,
                                  fallbackBrowserBundleID: fallback)
    }
}
