import Foundation

/// Тесты чистой логики списка правил: группировка, фильтрация, сортировка.
final class Runner {
    private var failures = 0
    private var checks = 0

    func check(_ condition: Bool, _ title: String) {
        checks += 1
        if !condition {
            failures += 1
            print("FAIL: \(title)")
        }
    }

    func equal<T: Equatable>(_ lhs: T, _ rhs: T, _ title: String) {
        checks += 1
        if lhs != rhs {
            failures += 1
            print("FAIL: \(title)\n  получено: \(lhs)\n  ожидалось: \(rhs)")
        }
    }

    func run() -> Int32 {
        let slackRule1 = Rule(host: "figma.com", pathPattern: nil,
                              sourceBundleID: "com.tinyspeck.slackmacgap", sourceName: "Slack",
                              destination: .browser("com.google.Chrome"))
        let slackRule2 = Rule(host: "linear.app", pathPattern: nil,
                              sourceBundleID: "com.tinyspeck.slackmacgap", sourceName: "Slack",
                              destination: .browser("com.google.Chrome"))
        let linearRule = Rule(host: "docs.google.com", pathPattern: nil,
                              sourceBundleID: "com.linear", sourceName: "Linear",
                              destination: .browser("com.google.Chrome"))
        let globalRule = Rule(host: nil, pathPattern: nil,
                              sourceBundleID: nil, sourceName: nil,
                              destination: .browser("org.mozilla.firefox"))
        let pathRule = Rule(host: nil, pathPattern: "/issue/*",
                            sourceBundleID: "com.linear", sourceName: "Linear",
                            destination: .browser("com.google.Chrome"))
        let rules = [slackRule1, slackRule2, linearRule, globalRule, pathRule]

        // Группы: порядок по названию источника, правила внутри по сайту
        let groups = RuleListModel.groups(from: rules)
        equal(groups.count, 3, "три группы: два источника и правила без источника")
        equal(Set(groups.map(\.title)), Set(["Linear", "Slack", L10n.text("Любое приложение")]),
              "заголовки групп: имена источников и «Любое приложение»")
        let sortedTitles = groups.map(\.title).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        equal(groups.map(\.title), sortedTitles, "группы всегда отсортированы по названию")
        let linearGroup = groups.first { $0.title == "Linear" }
        equal(linearGroup?.rules.count, 2, "в группе Linear два правила")
        equal(linearGroup?.rules.first?.pathPattern, "/issue/*",
              "по возрастанию правило без сайта идёт первым: пустой ключ меньше домена")
        equal(linearGroup?.rules.last?.host, "docs.google.com", "домен замыкает группу по возрастанию")

        // Направление меняет только строки, группы остаются по алфавиту
        let descending = RuleListModel.groups(from: rules, sort: .site, ascending: false)
        equal(descending.map(\.title), groups.map(\.title), "порядок групп не зависит от направления")
        equal(descending.first { $0.title == "Linear" }?.rules.first?.host, "docs.google.com",
              "по убыванию домен поднимается наверх")

        // Сортировка по назначению
        let byDestination = RuleListModel.groups(from: rules, sort: .destination)
        let globalGroup = byDestination.first { $0.sourceBundleID == nil }
        equal(globalGroup?.rules.count, 1, "глобальное правило в своей группе")
        equal(byDestination.first { $0.title == "Linear" }?.rules.count, 2,
              "сортировка по назначению не теряет правила")

        // Поиск
        equal(RuleListModel.groups(from: rules, query: "figma").count, 1, "поиск по сайту оставляет одну группу")
        equal(RuleListModel.groups(from: rules, query: "chrome").count, 2, "поиск по назначению оставляет две группы")
        equal(RuleListModel.groups(from: rules, query: "figma").first?.rules.count, 1, "поиск по сайту оставляет одно правило")
        equal(RuleListModel.groups(from: rules, query: "chrome").reduce(0) { $0 + $1.rules.count }, 4,
              "поиск по имени назначения находит четыре правила")
        equal(RuleListModel.groups(from: rules, query: "issue").first?.rules.first?.pathPattern, "/issue/*",
              "поиск по пути находит правило")
        equal(RuleListModel.groups(from: rules, query: "нет-такого").count, 0, "бессмысленный запрос даёт пусто")
        equal(RuleListModel.groups(from: rules, query: "   ").count, 3, "пробелы не считаются запросом")

        // Фильтр по источнику
        equal(RuleListModel.groups(from: rules, sourceFilter: "com.linear").reduce(0) { $0 + $1.rules.count }, 2,
              "фильтр по источнику оставляет два правила")
        equal(RuleListModel.groups(from: rules, sourceFilter: RuleListModel.anySourceKey).count, 3,
              "ключ «любое приложение» не фильтрует")
        equal(RuleListModel.groups(from: rules, sourceFilter: "нет.такого").count, 0,
              "неизвестный источник даёт пустой список")

        // Заголовок группы без источника
        equal(RuleListModel.groupTitle(for: [globalRule]), L10n.text("Любое приложение"),
              "правило без источника подписано как «Любое приложение»")
        equal(RuleListModel.groupTitle(for: []), L10n.text("Любое приложение"), "пустая группа тоже подписана")

        // Согласование числа
        equal(RuleListModel.counter(1, singular: "Счётчик: правило", few: "Счётчик: правила", many: "Счётчик: правил"),
              L10n.text("Счётчик: правило"), "одно правило")
        equal(RuleListModel.counter(3, singular: "Счётчик: правило", few: "Счётчик: правила", many: "Счётчик: правил"),
              L10n.text("Счётчик: правила"), "три правила")
        equal(RuleListModel.counter(11, singular: "Счётчик: правило", few: "Счётчик: правила", many: "Счётчик: правил"),
              L10n.text("Счётчик: правил"), "одиннадцать правил")
        equal(RuleListModel.counter(21, singular: "Счётчик: правило", few: "Счётчик: правила", many: "Счётчик: правил"),
              L10n.text("Счётчик: правило"), "двадцать одно правило")
        equal(RuleListModel.counter(0, singular: "Счётчик: правило", few: "Счётчик: правила", many: "Счётчик: правил"),
              L10n.text("Счётчик: правил"), "ноль правил")

        // Переход выделения с клавиатуры
        equal(RuleListModel.move(.down, from: nil, count: 5), 0, "↓ без выделения - первая строка")
        equal(RuleListModel.move(.up, from: nil, count: 5), 4, "↑ без выделения - последняя строка")
        equal(RuleListModel.move(.down, from: 2, count: 5), 3, "↓ на строку ниже")
        equal(RuleListModel.move(.up, from: 2, count: 5), 1, "↑ на строку выше")
        equal(RuleListModel.move(.down, from: 4, count: 5), 4, "на последней строке ↓ не выходит за список")
        equal(RuleListModel.move(.up, from: 0, count: 5), 0, "на первой строке ↑ не выходит за список")
        equal(RuleListModel.move(.first, from: 3, count: 5), 0, "Home - первая строка")
        equal(RuleListModel.move(.last, from: 1, count: 5), 4, "End - последняя строка")
        equal(RuleListModel.move(.pageDown, from: 1, count: 20, pageSize: 6), 7, "PageDown на страницу")
        equal(RuleListModel.move(.pageUp, from: 7, count: 20, pageSize: 6), 1, "PageUp на страницу")
        equal(RuleListModel.move(.pageDown, from: 18, count: 20, pageSize: 6), 19, "PageDown прижимается к концу")
        equal(RuleListModel.move(.pageUp, from: 2, count: 20, pageSize: 6), 0, "PageUp прижимается к началу")
        equal(RuleListModel.move(.down, from: nil, count: 0), nil, "пустой список - выделять нечего")
        equal(RuleListModel.move(.last, from: nil, count: 0), nil, "пустой список и End")
        equal(RuleListModel.move(.down, from: 0, count: 3, pageSize: 0), 1, "нулевой размер страницы не ломает ↑↓")

        print(failures == 0
              ? "OK: \(checks) проверок списка пройдено"
              : "ПРОВАЛЕНО: \(failures) из \(checks)")
        return failures == 0 ? 0 : 1
    }
}

@main
struct Tests {
    static func main() {
        exit(Runner().run())
    }
}
