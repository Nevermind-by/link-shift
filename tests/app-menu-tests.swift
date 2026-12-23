import AppKit
import Foundation

// Проверки главного меню и отмены удаления правил.
// Меню собирается без запуска приложения: AppMenu.makeMainMenu() не требует NSApp.

final class MenuRunner {
    var failures = 0
    var checks = 0

    func check(_ condition: Bool, _ message: String, line: Int = #line) {
        checks += 1
        if !condition {
            failures += 1
            print("FAIL [\(line)]: \(message)")
        }
    }

    func run() -> Int32 {
        let menu = AppMenu.makeMainMenu()
        check(menu.numberOfItems == 3, "в главном меню три раздела")

        func submenu(_ title: String) -> NSMenu? {
            menu.items.first { $0.submenu?.title == title }?.submenu
        }

        func item(_ menu: NSMenu?, _ action: Selector) -> NSMenuItem? {
            menu?.items.first { $0.action == action }
        }

        let edit = submenu(L10n.text("Правка"))
        check(edit != nil, "есть раздел «Правка»")

        // Без этих привязок вставка и копирование в полях не работают:
        // у приложения с политикой .accessory нет другого источника сочетаний.
        let paste = item(edit, #selector(NSText.paste(_:)))
        check(paste?.keyEquivalent == "v", "⌘V привязан к «Вставить»")
        check(paste?.keyEquivalentModifierMask == [.command], "у «Вставить» ровно ⌘")
        check(item(edit, #selector(NSText.copy(_:)))?.keyEquivalent == "c", "⌘C привязан к «Копировать»")
        check(item(edit, #selector(NSText.cut(_:)))?.keyEquivalent == "x", "⌘X привязан к «Вырезать»")
        check(item(edit, #selector(NSText.selectAll(_:)))?.keyEquivalent == "a", "⌘A привязан к «Выбрать всё»")

        let undoItem = edit?.items.first { $0.action == Selector(("undo:")) }
        check(undoItem?.keyEquivalent == "z", "⌘Z привязан к «Отменить»")
        check(undoItem?.keyEquivalentModifierMask == [.command], "у «Отменить» ровно ⌘")

        let redoItem = edit?.items.first { $0.action == Selector(("redo:")) }
        check(redoItem?.keyEquivalent == "Z", "⇧⌘Z привязан к «Повторить»")
        check(redoItem?.keyEquivalentModifierMask == [.command], "у «Повторить» ⌘ и заглавная клавиша")

        let app = submenu("Link Shift")
        check(app != nil, "есть меню приложения")
        check(item(app, #selector(NSApplication.terminate(_:)))?.keyEquivalent == "q", "⌘Q завершает приложение")
        check(item(app, #selector(NSApplication.orderFrontStandardAboutPanel(_:))) != nil,
              "есть пункт «О программе»")

        let window = submenu(L10n.text("Окно"))
        check(item(window, #selector(NSWindow.performClose(_:)))?.keyEquivalent == "w", "⌘W закрывает окно")
        check(item(window, #selector(NSWindow.performMiniaturize(_:)))?.keyEquivalent == "m", "⌘M сворачивает окно")

        let withoutAction = menu.items
            .compactMap { $0.submenu?.items }
            .flatMap { $0 }
            .filter { $0.action == nil && !$0.isSeparatorItem }
        check(withoutAction.isEmpty, "у всех пунктов задано действие")

        // MARK: сочетание реально вызывает действие
        // Проверяем не только привязку клавиши, но и то, что нажатие доходит до команды:
        // именно этого не хватало приложению без главного меню.
        final class Recorder: NSObject {
            var called: [String] = []
            @objc func paste(_ sender: Any?) { called.append("paste") }
            @objc func copy(_ sender: Any?) { called.append("copy") }
            @objc func cut(_ sender: Any?) { called.append("cut") }
            @objc func selectAll(_ sender: Any?) { called.append("selectAll") }
            @objc func undo(_ sender: Any?) { called.append("undo") }
            @objc func redo(_ sender: Any?) { called.append("redo") }
        }

        func keyEvent(_ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown,
                             location: .zero,
                             modifierFlags: flags,
                             timestamp: 0,
                             windowNumber: 0,
                             context: nil,
                             characters: characters,
                             charactersIgnoringModifiers: characters,
                             isARepeat: false,
                             keyCode: 9)
        }

        if let edit {
            let recorder = Recorder()
            edit.items.forEach { $0.target = recorder }
            for (characters, flags, expected) in [("v", NSEvent.ModifierFlags.command, "paste"),
                                                  ("c", NSEvent.ModifierFlags.command, "copy"),
                                                  ("x", NSEvent.ModifierFlags.command, "cut"),
                                                  ("z", NSEvent.ModifierFlags.command, "undo"),
                                                  ("Z", [.command, .shift], "redo")] {
                guard let event = keyEvent(characters, flags) else {
                    check(false, "событие \(characters) создано")
                    continue
                }
                let handled = edit.performKeyEquivalent(with: event)
                check(handled && recorder.called.contains(expected), "сочетание вызывает \(expected)")
            }
        }

        // MARK: отмена удаления
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("linkswitch-undo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storage = RuleStorage(directory: dir)
        storage.add(host: "first.example", sourceBundleID: nil, sourceName: nil,
                    destination: .browser("com.google.Chrome"))
        storage.add(host: "second.example", sourceBundleID: nil, sourceName: nil,
                    destination: .browser("com.apple.Safari"))
        storage.add(host: "third.example", sourceBundleID: nil, sourceName: nil,
                    destination: .browser("org.mozilla.firefox"))
        check(storage.rules.count == 3, "три правила добавлены")

        let second = storage.rules[1]
        let secondID = second.id
        check(storage.remove(id: secondID), "правило удалено")
        check(storage.rules.count == 2, "после удаления осталось два")

        check(storage.restore(second, at: 1), "правило возвращено")
        check(storage.rules.count == 3, "после возврата снова три")
        check(storage.rules[1].id == secondID, "идентификатор сохранён")
        check(storage.rules.map(\.host) == ["first.example", "second.example", "third.example"],
              "порядок восстановлен: приоритет правила не изменился")

        // Повторный возврат того же правила не создаёт дубль.
        check(!storage.restore(second, at: 1), "повторный возврат отклонён")
        check(storage.rules.count == 3, "дубль не появился")

        // Возврат на диск: правило переживает перечитывание файла.
        let reloaded = RuleStorage(directory: dir)
        check(reloaded.rules.map(\.host) == storage.rules.map(\.host), "порядок сохранён на диске")

        // Индекс за границей списка не ломает вставку.
        let extra = Rule(host: "fourth.example", destination: .browser("com.google.Chrome"))
        check(storage.restore(extra, at: 99), "индекс больше длины принимается")
        check(storage.rules.last?.host == "fourth.example", "правило встало в конец")

        print(failures == 0 ? "OK: \(checks) проверок пройдено" : "ПРОВАЛЕНО \(failures) из \(checks)")
        return failures == 0 ? 0 : 1
    }
}

@main
struct MenuTests {
    static func main() {
        _ = NSApplication.shared
        exit(MenuRunner().run())
    }
}
