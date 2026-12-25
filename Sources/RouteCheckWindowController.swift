import AppKit

@MainActor
final class RouteCheckWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let storage: RuleStorage
    private var window: NSWindow?
    private let urlField = NSTextField()
    private let resultCard = RuleCardView(frame: .zero)
    private let resultTitle = NSTextField(labelWithString: "")
    private let resultDetail = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(labelWithString: "")

    init(storage: RuleStorage) {
        self.storage = storage
        super.init()
    }

    func show(relativeTo parent: NSWindow?) {
        if window == nil { build(relativeTo: parent) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let window { window.makeFirstResponder(urlField) }
    }

    private func build(relativeTo parent: NSWindow?) {
        let window = LinkShiftWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 330),
                                     styleMask: [.titled, .closable],
                                     backing: .buffered, defer: false)
        window.title = L10n.text("Проверить ссылку")
        window.delegate = self
        window.isReleasedWhenClosed = false
        if let parent {
            let origin = NSPoint(x: parent.frame.midX - window.frame.width / 2,
                                 y: parent.frame.midY - window.frame.height / 2)
            window.setFrameOrigin(origin)
        } else {
            window.center()
        }

        let heading = NSTextField(labelWithString: L10n.text("Куда откроется ссылка?"))
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        let subtitle = NSTextField(labelWithString: L10n.text("Проверка показывает правило и назначение. Ссылка не открывается, правила не меняются."))
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.maximumNumberOfLines = 2
        subtitle.lineBreakMode = .byWordWrapping

        let urlLabel = fieldLabel(L10n.text("Ссылка"))
        urlField.placeholderString = "https://example.com/project/issue"
        urlField.font = .systemFont(ofSize: 13)
        urlField.delegate = self
        urlField.target = self
        urlField.action = #selector(checkRoute)
        urlField.setAccessibilityLabel(L10n.text("Ссылка для проверки"))
        urlField.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let sourceLabel = fieldLabel(L10n.text("Откуда открывается"))
        let items = sourceItems()
        let chooser = SearchChooser(items: items, selectedPayload: -1)
        sourceChooser = chooser
        chooser.accessibilityLabel = L10n.text("Приложение-источник")
        chooser.button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        chooser.button.widthAnchor.constraint(equalToConstant: 300).isActive = true
        let sourceHint = NSTextField(labelWithString: L10n.text("Без источника правила для конкретного приложения не учитываются."))
        sourceHint.font = .systemFont(ofSize: 11)
        sourceHint.textColor = .secondaryLabelColor
        sourceHint.maximumNumberOfLines = 2
        sourceHint.lineBreakMode = .byWordWrapping

        let button = NSButton(title: L10n.text("Проверить"), target: self, action: #selector(checkRoute))
        button.bezelStyle = .rounded
        button.bezelColor = .controlAccentColor
        button.keyEquivalent = "\r"
        button.attributedTitle = NSAttributedString(
            string: button.title,
            attributes: [.foregroundColor: NSColor.white,
                         .font: NSFont.systemFont(ofSize: 13, weight: .medium)]
        )
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true

        resultTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        resultDetail.font = .systemFont(ofSize: 12)
        resultDetail.textColor = .secondaryLabelColor
        resultDetail.maximumNumberOfLines = 3
        resultDetail.lineBreakMode = .byWordWrapping
        let resultStack = NSStackView(views: [resultTitle, resultDetail])
        resultStack.orientation = .vertical
        resultStack.alignment = .leading
        resultStack.spacing = 4
        resultStack.translatesAutoresizingMaskIntoConstraints = false
        resultCard.fillColor = RulePalette.selection
        resultCard.borderColor = .clear
        resultCard.cornerRadius = 9
        resultCard.translatesAutoresizingMaskIntoConstraints = false
        resultCard.addSubview(resultStack)
        NSLayoutConstraint.activate([
            resultStack.leadingAnchor.constraint(equalTo: resultCard.leadingAnchor, constant: 14),
            resultStack.trailingAnchor.constraint(equalTo: resultCard.trailingAnchor, constant: -14),
            resultStack.topAnchor.constraint(equalTo: resultCard.topAnchor, constant: 12),
            resultStack.bottomAnchor.constraint(equalTo: resultCard.bottomAnchor, constant: -12)
        ])
        resultCard.isHidden = true

        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = RulePalette.errorText
        errorLabel.maximumNumberOfLines = 2
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.isHidden = true

        let stack = NSStackView(views: [heading, subtitle, urlLabel, urlField, sourceLabel,
                                        chooser.button, sourceHint, button, errorLabel, resultCard])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(14, after: subtitle)
        stack.setCustomSpacing(14, after: chooser.button)
        stack.setCustomSpacing(10, after: sourceHint)
        stack.setCustomSpacing(4, after: urlLabel)
        stack.setCustomSpacing(4, after: sourceLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
            subtitle.widthAnchor.constraint(equalTo: stack.widthAnchor),
            urlField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            sourceHint.widthAnchor.constraint(equalTo: stack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            resultCard.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        self.window = window
    }

    private func fieldLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func sourceItems() -> [ChooserItem] {
        var options: [(name: String, bundleID: String)] = []
        for app in AppLinkResolver.allApplications() { options.append((app.name, app.bundleID)) }
        for rule in storage.rules {
            guard let id = rule.sourceBundleID, !options.contains(where: { $0.bundleID == id }) else { continue }
            options.append((rule.sourceName ?? BrowserCatalog.displayName(forBundleID: id), id))
        }
        var items = [ChooserItem(title: L10n.text("любое приложение"), subtitle: nil, bundleID: nil,
                                 icon: nil, payload: -1)]
        items += options.enumerated().map { index, app in
            ChooserItem(title: app.name, subtitle: app.bundleID, bundleID: app.bundleID,
                        icon: RuleIcon.application(app.bundleID, size: 18), payload: index)
        }
        // SearchChooser хранит payload, а исходные Bundle ID нужны для расчёта.
        sourceBundleIDs = options.map(\.bundleID)
        sourceNames = Dictionary(uniqueKeysWithValues: options.map { ($0.bundleID, $0.name) })
        return items
    }

    private var sourceBundleIDs: [String] = []
    private var sourceNames: [String: String] = [:]
    private var sourceChooser: SearchChooser?

    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === urlField {
            errorLabel.isHidden = true
        }
    }

    @objc private func checkRoute() {
        guard let selected = sourceChooser?.selection else { return }
        let source: SourceApp?
        if sourceBundleIDs.indices.contains(selected.payload) {
            let id = sourceBundleIDs[selected.payload]
            source = SourceApp(bundleID: id, displayName: sourceNames[id] ?? id, pid: nil, bundleURL: nil)
        } else {
            source = nil
        }
        let outcome = RouteCheckModel.evaluate(
            rawURL: urlField.stringValue,
            source: source,
            rules: storage.rules,
            settings: storage.settings,
            selfBundleID: Bundle.main.bundleIdentifier ?? AppIdentity.bundleID
        )
        show(outcome)
    }

    private func show(_ outcome: RouteCheckOutcome) {
        errorLabel.isHidden = true
        resultCard.isHidden = false
        switch outcome {
        case .invalidURL:
            resultCard.isHidden = true
            errorLabel.stringValue = L10n.text("Нужна полная ссылка http:// или https:// с доменом.")
            errorLabel.isHidden = false
        case .prompt:
            resultTitle.textColor = .labelColor
            resultTitle.stringValue = L10n.text("Правило не найдено")
            resultDetail.stringValue = L10n.text("Link Shift покажет окно выбора: куда открыть ссылку и запомнить ли выбор.")
        case .destination(let name, let kind, let rule, let warning):
            if let warning {
                resultTitle.textColor = RulePalette.warningText
                resultTitle.stringValue = L10n.text("Маршрут не сработает")
                var lines = [warning]
                if let rule { lines.append(L10n.format("Правило: %@", rule)) }
                resultDetail.stringValue = lines.joined(separator: "\n")
            } else {
                resultTitle.textColor = .labelColor
                resultTitle.stringValue = L10n.format(kind == .application ? "Откроется в приложении %@" : "Откроется в %@", name)
                resultDetail.stringValue = rule.map { L10n.format("Сработает правило: %@", $0) }
                    ?? L10n.text("Правило не найдено. Включён автоматический режим: ссылка откроется в выбранном браузере.")
            }
        }
        // Результат появляется ниже кнопки без переноса фокуса. Озвучиваем его явно:
        // иначе VoiceOver после нажатия «Проверить» молчит об изменившемся тексте.
        let spoken = errorLabel.isHidden
            ? [resultTitle.stringValue, resultDetail.stringValue].filter { !$0.isEmpty }.joined(separator: ". ")
            : errorLabel.stringValue
        AccessibilityAnnouncer.announce(spoken)
    }
}
