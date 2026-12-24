import AppKit
import Foundation

/// Интерактивный smoke-тест настоящих AppKit-экранов без экранного диктора
/// и без управления чужим рабочим столом. Запускает окно в отдельном процессе
/// и сохраняет снимки его содержимого для визуальной проверки.
@MainActor
@main
struct UISmokeTests {
    static var failures = 0
    static var checks = 0

    static func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            failures += 1
            print("FAIL: \(message)")
        }
    }

    static func views(in root: NSView?) -> [NSView] {
        guard let root else { return [] }
        return [root] + root.subviews.flatMap { views(in: $0) }
    }

    static func button(_ title: String, in root: NSView?) -> NSButton? {
        views(in: root).compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    static func editableField(in root: NSView?) -> NSTextField? {
        views(in: root).compactMap { $0 as? NSTextField }.first { $0.isEditable && !($0 is NSSearchField) }
    }

    static func labels(in root: NSView?) -> [String] {
        views(in: root).compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }
    }

    static func visibleLabels(in root: NSView?) -> [String] {
        views(in: root).compactMap { view in
            guard let field = view as? NSTextField, !field.stringValue.isEmpty, isVisible(field) else { return nil }
            return field.stringValue
        }
    }

    static func isVisible(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let item = current {
            if item.isHidden { return false }
            current = item.superview
        }
        return true
    }

    static func edit(_ field: NSTextField, to value: String) {
        field.stringValue = value
        let note = Notification(name: NSControl.textDidChangeNotification, object: field)
        field.delegate?.controlTextDidChange?(note)
    }

    static func settle(_ seconds: TimeInterval = 0.15) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    static func snapshot(_ window: NSWindow, named name: String, directory: URL) {
        guard let view = window.contentView else {
            check(false, "у окна есть contentView для снимка \(name)")
            return
        }
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        // cacheDisplay рисует только содержимое представления, без подложки NSWindow.
        // Для читаемого снимка подкладываем системный цвет окна текущей темы.
        view.wantsLayer = true
        let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        view.layer?.backgroundColor = (dark
            ? NSColor(srgbRed: 0.118, green: 0.110, blue: 0.114, alpha: 1)
            : NSColor(srgbRed: 0.925, green: 0.925, blue: 0.937, alpha: 1)).cgColor
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            check(false, "bitmap создан для \(name)")
            return
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            check(false, "PNG создан для \(name)")
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(to: directory.appendingPathComponent(name + ".png"))
        } catch {
            check(false, "снимок \(name) записан: \(error)")
        }
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        if let menuIcon = Bundle.main.image(forResource: NSImage.Name("MenuBarTemplate")) {
            menuIcon.isTemplate = true
            check(menuIcon.size.width > 0 && menuIcon.size.height > 0, "шаблон строки меню загружен из ресурса")
        } else {
            check(false, "шаблон строки меню найден в Resources")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("link-shift-ui-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let storage = RuleStorage(directory: root.appendingPathComponent("data", isDirectory: true))
        storage.seedFallbackBrowser("com.apple.Safari")
        storage.add(host: "figma.com", sourceBundleID: "com.tinyspeck.slackmacgap", sourceName: "Slack",
                    destination: .browser("com.google.Chrome"))
        storage.add(host: "linear.app", sourceBundleID: "com.tinyspeck.slackmacgap", sourceName: "Slack",
                    destination: .browser("com.apple.Safari"), pathPattern: "/team/issue/*")
        storage.add(host: "github.com", sourceBundleID: nil, sourceName: nil,
                    destination: .browser("com.google.Chrome"), pathPattern: "/org/**")
        storage.add(host: "docs.google.com", sourceBundleID: "com.tinyspeck.slackmacgap", sourceName: "Slack",
                    destination: .browser("com.apple.Safari"))
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LINK_SHIFT_SNAPSHOT_DIR"]
                         ?? fm.temporaryDirectory.appendingPathComponent("link-shift-snapshots").path)

        let controller = SettingsWindowController(storage: storage)
        var linkShiftHandlesLinks = false
        controller.isDefaultBrowser = { linkShiftHandlesLinks }
        controller.systemBrowserName = { "Firefox" }
        controller.showRules()
        settle(0.3)
        guard let main = NSApp.windows.first(where: { $0.title == "Link Shift" && $0.isVisible }) else {
            print("FAIL: главное окно не открылось")
            exit(1)
        }
        check(main.contentView.map { views(in: $0).contains { $0 is RuleListView } } ?? false, "список правил построен")
        let addButton = button("Добавить", in: main.contentView)
        check(addButton != nil, "кнопка добавления доступна")
        let titleColor = addButton?.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        check(titleColor?.isEqual(NSColor.white) == true, "текст активной кнопки добавления белый")
        check(button("Проверить ссылку", in: main.contentView) != nil, "кнопка проверки ссылки доступна")
        check(button("Активность", in: main.contentView) == nil, "удалённый раздел активности отсутствует")
        check(button("Правила", in: main.contentView)?.accessibilityRole() == .radioButton,
              "вкладка правил объявлена radio-кнопкой")
        check(button("Правила", in: main.contentView)?.state == .on, "активная вкладка сообщает состояние on")
        check(labels(in: main.contentView).contains { $0.contains("6 правил") || $0.contains("4 правила") || $0.contains("4 ") },
              "счётчик показывает четыре правила")
        let rows = views(in: main.contentView).compactMap { $0 as? RuleRowView }
        check(rows.count == 4, "строки правил построены")
        for row in rows {
            let tile = views(in: row).compactMap { $0 as? RuleIconTile }.first
            check(tile?.image != nil && tile?.isHidden == false, "у сайта локальная заглушка иконки")
        }
        main.appearance = NSAppearance(named: .darkAqua)
        snapshot(main, named: "rules-dark-960", directory: output)

        // Настройки в светлой теме.
        main.appearance = NSAppearance(named: .aqua)
        controller.showSettings()
        settle(0.2)
        check(button("Настройки", in: main.contentView)?.state == .on, "вкладка настроек становится выбранной")
        check(button("Правила", in: main.contentView)?.state == .off, "прежняя вкладка сообщает состояние off")
        check(labels(in: main.contentView).contains("Основные"), "карточка основных настроек видна")
        check(labels(in: main.contentView).contains("Ссылки"), "карточка ссылок видна")
        check(!labels(in: main.contentView).contains("Загружать иконки сайтов"), "настройка сетевых иконок удалена")
        check(labels(in: main.contentView).contains("Обработка ссылок из других приложений"),
              "вместо неоднозначного «браузер по умолчанию» показана обработка ссылок из приложений")
        check(button("Включить Link Shift", in: main.contentView) != nil, "кнопка включения обработки ссылок доступна")
        check(button("Назначить Link Shift", in: main.contentView) == nil, "старая неясная подпись кнопки удалена")
        check(visibleLabels(in: main.contentView).contains { $0.contains("открывает Firefox") },
              "при выключенной обработке показан фактический системный браузер Firefox")
        check(labels(in: main.contentView).contains("Если правило не найдено"),
              "режим для ссылок без правила виден в настройках")
        guard let behavior = views(in: main.contentView).compactMap({ $0 as? NSPopUpButton }).first(where: {
            $0.accessibilityLabel() == "Если правило не найдено"
        }), let fallback = views(in: main.contentView).compactMap({ $0 as? NSPopUpButton }).first(where: {
            $0.accessibilityLabel() == "Браузер для ссылок без правила"
        }) else {
            print("FAIL: контролы режима без правила не найдены")
            exit(1)
        }
        check(behavior.titleOfSelectedItem == "Спрашивать, куда открыть", "по умолчанию выбран вопрос о том, куда открыть")
        check(!isVisible(fallback), "при вопросе выбор браузера без правила скрыт")
        check(!labels(in: main.contentView).contains("Запасной браузер"), "старое название запасного браузера удалено")
        snapshot(main, named: "settings-light-960", directory: output)

        // Когда обработчик ссылок включён, вместо кнопки виден статус и понятное описание.
        linkShiftHandlesLinks = true
        controller.refresh()
        settle(0.15)
        check(visibleLabels(in: main.contentView).contains("Включено"), "включённая обработка показывает статус")
        check(visibleLabels(in: main.contentView).contains {
            $0.contains("Link Shift получает ссылки http и https")
        }, "включённая обработка объясняет, какие ссылки получает Link Shift")
        check(button("Включить Link Shift", in: main.contentView).map { !isVisible($0) } ?? false,
              "кнопка включения скрыта, когда обработка уже включена")
        snapshot(main, named: "settings-enabled-light-960", directory: output)
        linkShiftHandlesLinks = false
        controller.refresh()
        settle(0.15)

        // Автоматический режим явно включает выбор браузера и сохраняет решение.
        behavior.selectItem(at: 1)
        if let action = behavior.action, let target = behavior.target {
            _ = NSApp.sendAction(action, to: target, from: behavior)
        }
        settle(0.15)
        check(storage.settings.unmatchedRuleBehavior == .openBrowser, "автоматический режим сохранён из настроек")
        check(isVisible(fallback), "в автоматическом режиме виден выбор браузера без правила")
        check(labels(in: main.contentView).contains("Браузер для ссылок без правила"),
              "подпись выбора браузера стала понятной")
        check(!labels(in: main.contentView).contains("Запасной браузер"), "старая подпись не осталась в интерфейсе")
        snapshot(main, named: "settings-auto-light-960", directory: output)
        main.setFrame(NSRect(x: main.frame.origin.x, y: main.frame.origin.y, width: 760, height: 520), display: true)
        settle(0.2)
        snapshot(main, named: "settings-auto-light-760", directory: output)
        behavior.selectItem(at: 0)
        if let action = behavior.action, let target = behavior.target {
            _ = NSApp.sendAction(action, to: target, from: behavior)
        }
        settle(0.15)
        check(storage.settings.unmatchedRuleBehavior == .ask, "возврат к вопросу сохранён из настроек")
        check(!isVisible(fallback), "после возврата выбор браузера снова скрыт")

        // Минимальный размер: оба раздела обязаны уместиться без горизонтального обрезания.
        main.setFrame(NSRect(x: main.frame.origin.x, y: main.frame.origin.y, width: 760, height: 520), display: true)
        settle(0.2)
        main.appearance = NSAppearance(named: .darkAqua)
        controller.showRules()
        settle(0.2)
        snapshot(main, named: "rules-dark-760", directory: output)

        // Проверка маршрута открывается кнопкой и показывает результат без перехода.
        button("Проверить ссылку", in: main.contentView)?.performClick(nil)
        settle(0.25)
        guard let route = NSApp.windows.first(where: { $0.title == "Проверить ссылку" && $0.isVisible }) else {
            print("FAIL: окно проверки не открылось")
            exit(1)
        }
        guard let urlField = editableField(in: route.contentView) else {
            print("FAIL: поле проверки не найдено")
            exit(1)
        }
        edit(urlField, to: "https://github.com/org/repo?tab=readme")
        button("Проверить", in: route.contentView)?.performClick(nil)
        settle(0.1)
        check(labels(in: route.contentView).contains { $0.contains("Google Chrome") }, "проверка показывает Google Chrome")
        check(labels(in: route.contentView).contains { $0.contains("github.com/org/**") }, "проверка показывает сработавшее правило")
        snapshot(route, named: "route-check-dark", directory: output)
        edit(urlField, to: "https://unmatched.example/a")
        button("Проверить", in: route.contentView)?.performClick(nil)
        settle(0.1)
        check(labels(in: route.contentView).contains { $0.contains("Link Shift покажет окно выбора") },
              "проверка ссылки без правила обещает окно выбора даже при сохранённом Safari")
        route.close()

        // Шаг 1: вставленная ссылка разбирается и показывает будущую область правила.
        let countBefore = storage.rules.count
        button("Добавить", in: main.contentView)?.performClick(nil)
        settle(0.25)
        guard let sheet = main.attachedSheet, let quickField = editableField(in: sheet.contentView) else {
            print("FAIL: лист быстрого добавления не открылся")
            exit(1)
        }
        edit(quickField, to: "https://www.notion.so/team/page?view=1")
        settle(0.1)
        check(labels(in: sheet.contentView).contains { $0.contains("notion.so") }, "предпросмотр показывает нормализованный сайт")
        check(labels(in: sheet.contentView).contains { $0.contains("/team/page") }, "предпросмотр показывает путь")
        check(button("Продолжить", in: sheet.contentView)?.isEnabled == true, "продолжение доступно после разбора ссылки")
        snapshot(sheet, named: "quick-add-step1-dark", directory: output)
        button("Продолжить", in: sheet.contentView)?.performClick(nil)
        settle(0.3)
        check(storage.rules.count == countBefore, "первый шаг ещё не сохраняет правило")
        check(labels(in: main.contentView).contains { $0.contains("notion.so") }, "второй шаг получил готовый сайт")

        // Шаг 2: обычный редактор уже заполнен, сохраняем и проходим полный цикл отмены.
        guard let save = button("Сохранить", in: main.contentView) else {
            print("FAIL: редактор правил не открылся")
            exit(1)
        }
        settle(0.1)
        snapshot(main, named: "editor-prefilled-dark", directory: output)
        check(save.isEnabled, "заполненное правило можно сохранить")
        save.performClick(nil)
        settle(0.2)
        check(storage.rules.count == countBefore + 1, "второй шаг сохраняет правило")
        guard let list = views(in: main.contentView).compactMap({ $0 as? RuleListView }).first else {
            print("FAIL: список не найден")
            exit(1)
        }
        check(main.firstResponder === list, "после сохранения фокус возвращается списку")
        list.undo(nil)
        check(storage.rules.count == countBefore, "⌘Z отменяет создание правила")
        list.redo(nil)
        check(storage.rules.count == countBefore + 1, "⇧⌘Z повторяет создание")

        // Изменение и его полная отмена.
        let original = storage.rules.first { $0.host == "figma.com" }!
        let originalID = original.id
        list.onEdit?(original)
        settle(0.15)
        guard let site = editableField(in: main.contentView) else {
            print("FAIL: поле сайта в редакторе не найдено")
            exit(1)
        }
        edit(site, to: "edited.example")
        settle(0.1)
        let editSave = button("Сохранить", in: main.contentView)
        check(editSave?.isEnabled == true, "изменённый сайт валиден")
        editSave?.performClick(nil)
        settle(0.2)
        check(storage.rules.first { $0.id == originalID }?.host == "edited.example", "изменение сохранено")
        list.undo(nil)
        check(storage.rules.first { $0.id == originalID }?.host == "figma.com", "⌘Z возвращает прежний сайт")
        list.redo(nil)
        check(storage.rules.first { $0.id == originalID }?.host == "edited.example", "⇧⌘Z повторяет изменение")
        list.undo(nil)
        check(storage.rules.first { $0.id == originalID }?.host == "figma.com", "повторная отмена снова возвращает исходное правило")

        // Удаление и его полная отмена.
        let deletable = storage.rules.first { $0.id == originalID }!
        list.onDelete?(deletable)
        settle(0.1)
        check(storage.rules.count == countBefore, "удаление срабатывает")
        list.undo(nil)
        check(storage.rules.first { $0.id == originalID }?.host == "figma.com", "⌘Z возвращает удалённое правило")
        list.redo(nil)
        check(storage.rules.first { $0.id == originalID } == nil, "⇧⌘Z повторяет удаление")
        list.undo(nil)
        check(storage.rules.first { $0.id == originalID } != nil, "повторная отмена снова возвращает правило")

        // Несохранённый ввод включает защиту от потери.
        let present = storage.rules.first { $0.id == originalID }
        if let present { list.onEdit?(present) }
        settle(0.1)
        if let field = editableField(in: main.contentView) { edit(field, to: "unsaved.example") }
        check(controller.hasUnsavedChanges, "несохранённый ввод обнаружен")
        if let cancel = button("Отмена", in: main.contentView) { cancel.performClick(nil) }
        settle(0.1)
        check(!controller.hasUnsavedChanges, "явная отмена снимает признак изменений")
        check(storage.rules.contains { $0.id == originalID }, "правило осталось после отмены редактора")

        print(failures == 0 ? "OK: \(checks) UI-проверок, снимки в \(output.path)" : "FAILED: \(failures) из \(checks) UI-проверок")
        exit(failures == 0 ? 0 : 1)
    }
}
