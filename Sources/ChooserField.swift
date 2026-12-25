import AppKit

/// Элемент списка выбора в редакторе правил.
struct ChooserItem {
    let title: String
    let subtitle: String?
    let bundleID: String?
    let icon: NSImage?
    /// Индекс в массиве вызывающего кода: -1 у «любое приложение».
    let payload: Int
}

enum ChooserIcon {
    static func app(_ bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 18, height: 18)
        return image
    }

    /// Для «любого приложения» иконки нет: подставной глобус только путал.
    static func anyApplication() -> NSImage? { nil }
}

/// Таблица отдаёт Enter наружу: у попапа нет кнопки по умолчанию.
final class ChooserTable: NSTableView {
    var onEnter: (() -> Void)?
    var onClick: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onEnter?()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        onClick?()
    }
}

final class ChooserCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("ChooserCell")
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .systemFont(ofSize: 10)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 0),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -3)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ item: ChooserItem) {
        iconView.image = item.icon
        titleLabel.stringValue = item.title
        subtitleLabel.stringValue = item.subtitle ?? ""
        subtitleLabel.isHidden = item.subtitle == nil
        titleLabel.font = .systemFont(ofSize: 13)
    }
}

/// Кнопка вместо выпадающего списка: показывает иконку и выбранный пункт,
/// по нажатию открывает попап со строкой поиска и списком с иконками.
/// Так в редакторе правил можно напечатать часть названия или Bundle ID.
@MainActor
final class SearchChooser: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let button = NSButton(title: "", target: nil, action: nil)

    private let items: [ChooserItem]
    private var filtered: [ChooserItem]
    private var selected: ChooserItem?
    private let onChange: (() -> Void)?
    private let searchField = NSSearchField()
    private let table = ChooserTable()
    private var popover: NSPopover?

    var selection: ChooserItem? { selected }

    init(items: [ChooserItem], selectedPayload: Int?, onChange: (() -> Void)? = nil) {
        self.items = items
        self.filtered = items
        self.onChange = onChange
        super.init()
        self.selected = items.first { $0.payload == selectedPayload } ?? items.first

        button.bezelStyle = .rounded
        button.controlSize = .large
        button.cell?.lineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setButtonType(.momentaryPushIn)
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.alignment = .left
        button.target = self
        button.action = #selector(togglePopover)
        applySelectionToButton()
    }

    var accessibilityLabel: String? {
        get { button.title }
        set { button.setAccessibilityLabel(newValue) }
    }

    private func applySelectionToButton() {
        guard let selected else {
            button.title = L10n.text("не выбрано")
            return
        }
        button.title = selected.title
        button.image = selected.icon
        button.toolTip = selected.subtitle
    }

    @objc private func togglePopover() {
        if let popover, popover.isShown {
            popover.close()
            self.popover = nil
            return
        }
        show()
    }

    private func show() {
        let popover = NSPopover()
        popover.behavior = .transient

        let controller = NSViewController()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 300))

        searchField.placeholderString = L10n.text("Поиск по названию или Bundle ID")
        searchField.setAccessibilityLabel(L10n.text("Поиск по названию или Bundle ID"))
        searchField.stringValue = ""
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(chooseSelectedRow)
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("chooser"))
        column.resizingMask = .autoresizingMask
        if table.tableColumns.isEmpty {
            table.addTableColumn(column)
        }
        table.headerView = nil
        table.rowHeight = 36
        table.style = .inset
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(chooseSelectedRow)
        table.onEnter = { [weak self] in self?.chooseSelectedRow() }
        table.onClick = { [weak self] in self?.chooseSelectedRow() }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(searchField)
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            searchField.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        controller.view = container
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 340, height: 300)

        filtered = items
        table.reloadData()

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        container.window?.makeFirstResponder(searchField)
        self.popover = popover
    }

    func controlTextDidChange(_ notification: Notification) {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        filtered = items.enumerated().compactMap { index, item -> (Int, ChooserItem)? in
            let searchable = [item.title, item.subtitle, item.bundleID]
                .compactMap { $0 }.joined(separator: " ").lowercased()
            guard tokens.allSatisfy({ searchable.contains($0.lowercased()) }) else { return nil }
            let title = item.title.lowercased()
            let score = tokens.reduce(0) { partial, token in
                let word = token.lowercased()
                if title == word { return partial + 4 }
                if title.hasPrefix(word) { return partial + 3 }
                if title.contains(word) { return partial + 2 }
                return partial + 1
            }
            return (score * 10_000 - index, item)
        }.sorted { $0.0 > $1.0 }.map(\.1)
        table.reloadData()
        // Оставляем выбор пользователю: ввод запроса фильтрует и ранжирует варианты,
        // но не выбирает первый результат автоматически.
        table.deselectAll(nil)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard filtered.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: ChooserCell.identifier, owner: self) as? ChooserCell
            ?? ChooserCell(frame: NSRect(x: 0, y: 0, width: 320, height: 36))
        cell.configure(filtered[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {}

    @objc private func chooseSelectedRow() {
        // После фильтрации подсветка снята намеренно: Enter берёт первый видимый вариант.
        let row = table.selectedRow >= 0 ? table.selectedRow : (filtered.isEmpty ? -1 : 0)
        guard filtered.indices.contains(row) else { return }
        selected = filtered[row]
        applySelectionToButton()
        popover?.close()
        popover = nil
        onChange?()
    }
}
