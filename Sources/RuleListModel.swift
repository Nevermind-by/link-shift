import Foundation

/// Правила одного приложения-источника.
struct RuleGroup {
    let sourceBundleID: String?
    let title: String
    let rules: [Rule]
}

enum RuleListSort {
    case site
    case destination
}

/// Фильтрация, сортировка и группировка списка правил.
/// Логика вынесена из окна, чтобы её можно было проверить без AppKit.
enum RuleListModel {
    /// Ключ группы для правил без приложения-источника.
    static let anySourceKey = "__any__"

    static func groups(from rules: [Rule],
                       query: String = "",
                       sourceFilter: String? = nil,
                       sort: RuleListSort = .site,
                       ascending: Bool = true) -> [RuleGroup] {
        let filtered = filter(rules, query: query, sourceFilter: sourceFilter)
        let grouped = Dictionary(grouping: filtered) { $0.sourceBundleID ?? anySourceKey }
        let entries: [(key: String, title: String, rules: [Rule])] = grouped.map { key, groupRules in
            (key: key, title: groupTitle(for: groupRules), rules: groupRules)
        }
        return entries
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map { entry in
                RuleGroup(sourceBundleID: entry.key == anySourceKey ? nil : entry.key,
                          title: entry.title,
                          rules: entry.rules.sorted { isOrderedBefore($0, $1, sort: sort, ascending: ascending) })
            }
    }

    static func filter(_ rules: [Rule], query: String, sourceFilter: String?) -> [Rule] {
        var result = rules
        if let sourceFilter, sourceFilter != anySourceKey {
            result = result.filter { $0.sourceBundleID == sourceFilter }
        }
        let tokens = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return result }
        return result.filter { rule in
            let values = [
                rule.host ?? "",
                rule.pathPattern ?? "",
                rule.sourceName ?? "",
                rule.sourceBundleID ?? "",
                BrowserCatalog.displayName(forBundleID: rule.destination.bundleID),
                rule.destination.bundleID
            ].map { $0.lowercased() }
            return tokens.allSatisfy { token in values.contains { $0.contains(token) } }
        }
    }

    static func groupTitle(for rules: [Rule]) -> String {
        guard let first = rules.first else { return L10n.text("Любое приложение") }
        if let name = first.sourceName, !name.isEmpty { return name }
        if let bundleID = first.sourceBundleID { return BrowserCatalog.displayName(forBundleID: bundleID) }
        return L10n.text("Любое приложение")
    }

    /// Основной ключ сортировки. При равенстве порядок всегда по возрастанию,
    /// чтобы переключение направления не переставляло равные строки.
    static func isOrderedBefore(_ lhs: Rule, _ rhs: Rule, sort: RuleListSort, ascending: Bool) -> Bool {
        let left = primaryKey(lhs, sort: sort)
        let right = primaryKey(rhs, sort: sort)
        let primary = left.localizedStandardCompare(right)
        if primary != .orderedSame {
            return ascending ? primary == .orderedAscending : primary == .orderedDescending
        }
        let leftSite = (lhs.host ?? "", lhs.pathPattern ?? "")
        let rightSite = (rhs.host ?? "", rhs.pathPattern ?? "")
        let byHost = leftSite.0.localizedStandardCompare(rightSite.0)
        if byHost != .orderedSame { return byHost == .orderedAscending }
        return leftSite.1.localizedStandardCompare(rightSite.1) == .orderedAscending
    }

    /// Куда переходит выделение при навигации с клавиатуры.
    enum SelectionMove {
        case up
        case down
        case pageUp
        case pageDown
        case first
        case last
    }

    /// Новый индекс выделения. nil - список пуст.
    /// Без выделения ↑ уводит в конец списка, остальные переходы - в начало.
    static func move(_ move: SelectionMove, from current: Int?, count: Int, pageSize: Int = 8) -> Int? {
        guard count > 0 else { return nil }
        let page = max(1, pageSize)
        switch move {
        case .up:
            guard let current else { return count - 1 }
            return max(0, current - 1)
        case .down:
            guard let current else { return 0 }
            return min(count - 1, current + 1)
        case .pageUp:
            guard let current else { return 0 }
            return max(0, current - page)
        case .pageDown:
            guard let current else { return 0 }
            return min(count - 1, current + page)
        case .first:
            return 0
        case .last:
            return count - 1
        }
    }

    /// Согласование числа с существительным. Ключи локализации передаются вызывающим.
    static func counter(_ count: Int, singular: String, few: String, many: String) -> String {
        let russian = L10n.text("Сайт и путь") == "Сайт и путь"
        let value = abs(count)
        if !russian { return L10n.text(value == 1 ? singular : many) }
        let lastTwo = value % 100
        let last = value % 10
        if last == 1 && lastTwo != 11 { return L10n.text(singular) }
        if (2...4).contains(last) && !(12...14).contains(lastTwo) { return L10n.text(few) }
        return L10n.text(many)
    }

    private static func primaryKey(_ rule: Rule, sort: RuleListSort) -> String {
        switch sort {
        case .site:
            return [rule.host ?? "", rule.pathPattern ?? ""].joined(separator: " ")
        case .destination:
            return BrowserCatalog.displayName(forBundleID: rule.destination.bundleID)
        }
    }
}
