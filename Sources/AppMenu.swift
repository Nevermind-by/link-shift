import AppKit

/// Главное меню приложения.
///
/// У приложения с политикой `.accessory` меню не появляется само, но именно через
/// него AppKit раздаёт стандартные сочетания: ⌘Z, ⌘X, ⌘C, ⌘V, ⌘A. Без меню «Правка»
/// вставка в поля «Сайт», «Путь» и «Поиск» не работает вообще, поэтому меню
/// создаётся всегда, даже если строка меню у приложения не показывается.
enum AppMenu {
    static func install() {
        NSApp.mainMenu = makeMainMenu()
    }

    /// Отделено от `install()`, чтобы меню можно было проверить в тестах
    /// без запуска приложения и подключения к WindowServer.
    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        main.addItem(applicationMenuItem())
        main.addItem(editMenuItem())
        main.addItem(windowMenuItem())
        return main
    }

    private static func applicationMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Link Shift")
        menu.addItem(withTitle: L10n.text("О программе Link Shift"),
                     action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())
        let hide = menu.addItem(withTitle: L10n.text("Скрыть Link Shift"),
                                action: #selector(NSApplication.hide(_:)),
                                keyEquivalent: "h")
        hide.keyEquivalentModifierMask = [.command]
        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.text("Завершить Link Shift"),
                     action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q")
        item.submenu = menu
        return item
    }

    private static func editMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: L10n.text("Правка"))
        // Цели не назначаются: команды уходят по цепочке респондеров к полю ввода.
        menu.addItem(withTitle: L10n.text("Отменить"), action: Selector(("undo:")), keyEquivalent: "z")
        // У «Повторить» клавиша в верхнем регистре: AppKit иначе отдаёт ⇧⌘Z пункту
        // «Отменить», и повтор никогда не срабатывает.
        menu.addItem(withTitle: L10n.text("Повторить"), action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.text("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: L10n.text("Копировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: L10n.text("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: L10n.text("Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = menu
        return item
    }

    private static func windowMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: L10n.text("Окно"))
        menu.addItem(withTitle: L10n.text("Свернуть"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: L10n.text("Закрыть"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        item.submenu = menu
        return item
    }
}
