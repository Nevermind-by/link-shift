import AppKit

enum QuickAddResult {
    case cancel
    case manual
    case draft(LinkDraft, pathPattern: String?)
}

/// Первый шаг добавления правила: разобрать вставленную ссылку и показать,
/// что именно будет сопоставляться. Второй шаг - обычный редактор правила.
@MainActor
final class QuickAddWindowController: NSObject, NSTextFieldDelegate {
    private var sheet: NSWindow?
    private let urlField = NSTextField()
    private let scopePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let previewLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(labelWithString: "")
    private let continueButton = NSButton()
    private var completion: ((QuickAddResult) -> Void)?

    func present(parent: NSWindow?, completion: @escaping (QuickAddResult) -> Void) {
        guard let parent, sheet == nil else { completion(.cancel); return }
        self.completion = completion
        let sheet = LinkShiftWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 380),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = L10n.text("Новое правило")
        sheet.isReleasedWhenClosed = false

        let title = NSTextField(labelWithString: L10n.text("Из какой ссылки создать правило?"))
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        let subtitle = NSTextField(labelWithString: L10n.text("Вставьте ссылку. Link Shift покажет сайт и путь, а затем откроет редактор с готовыми полями."))
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.maximumNumberOfLines = 2
        subtitle.lineBreakMode = .byWordWrapping

        let urlLabel = label(L10n.text("Ссылка"))
        urlField.placeholderString = "https://example.com/project/issue"
        urlField.font = .systemFont(ofSize: 13)
        urlField.delegate = self
        urlField.target = self
        urlField.action = #selector(continueTapped)
        urlField.setAccessibilityLabel(L10n.text("Ссылка для правила"))
        urlField.heightAnchor.constraint(equalToConstant: 32).isActive = true

        previewLabel.font = .systemFont(ofSize: 12)
        previewLabel.textColor = .secondaryLabelColor
        previewLabel.maximumNumberOfLines = 3
        previewLabel.lineBreakMode = .byWordWrapping
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        let previewCard = RuleCardView(frame: .zero)
        previewCard.fillColor = RulePalette.selection
        previewCard.borderColor = .clear
        previewCard.cornerRadius = 9
        previewCard.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(previewLabel)
        NSLayoutConstraint.activate([
            previewLabel.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 12),
            previewLabel.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -12),
            previewLabel.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 10),
            previewLabel.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -10)
        ])

        let scopeLabel = label(L10n.text("Область правила"))
        scopePopup.addItem(withTitle: L10n.text("Весь сайт - любой путь"))
        scopePopup.addItem(withTitle: L10n.text("Только этот путь"))
        scopePopup.target = self
        scopePopup.action = #selector(scopeChanged)
        scopePopup.setAccessibilityLabel(L10n.text("Область правила"))
        scopePopup.heightAnchor.constraint(equalToConstant: 32).isActive = true
        scopePopup.widthAnchor.constraint(equalToConstant: 300).isActive = true

        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = RulePalette.errorText
        errorLabel.maximumNumberOfLines = 2
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.isHidden = true

        let cancel = NSButton(title: L10n.text("Отмена"), target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        cancel.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let manual = NSButton(title: L10n.text("Настроить вручную"), target: self, action: #selector(manualTapped))
        manual.bezelStyle = .rounded
        manual.heightAnchor.constraint(equalToConstant: 32).isActive = true
        continueButton.title = L10n.text("Продолжить")
        continueButton.target = self
        continueButton.action = #selector(continueTapped)
        continueButton.bezelStyle = .rounded
        continueButton.keyEquivalent = "\r"
        continueButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        styleContinueButton()

        let buttons = NSStackView(views: [cancel, NSView(), manual, continueButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        let stack = NSStackView(views: [title, subtitle, urlLabel, urlField, errorLabel,
                                        previewCard, scopeLabel, scopePopup, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(12, after: subtitle)
        stack.setCustomSpacing(4, after: urlLabel)
        stack.setCustomSpacing(10, after: errorLabel)
        stack.setCustomSpacing(10, after: previewCard)
        stack.setCustomSpacing(4, after: scopeLabel)
        stack.setCustomSpacing(16, after: scopePopup)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        sheet.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
            subtitle.widthAnchor.constraint(equalTo: stack.widthAnchor),
            urlField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            previewCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        self.sheet = sheet
        updatePreview()
        parent.beginSheet(sheet)
        sheet.makeFirstResponder(urlField)
    }

    private func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    func controlTextDidChange(_ obj: Notification) { updatePreview() }

    @objc private func scopeChanged() { updatePreview() }

    private var draft: LinkDraft? { LinkDraftParser.parse(urlField.stringValue) }

    private func updatePreview() {
        let raw = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let draft else {
            continueButton.isEnabled = false
            scopePopup.isEnabled = false
            previewLabel.stringValue = L10n.text("Здесь появится сайт и путь из ссылки.")
            errorLabel.stringValue = raw.isEmpty ? "" : L10n.text("Нужна полная ссылка http:// или https:// с доменом.")
            errorLabel.isHidden = raw.isEmpty
            styleContinueButton()
            return
        }
        continueButton.isEnabled = true
        scopePopup.isEnabled = true
        errorLabel.isHidden = true
        let hasExactPath = draft.exactPathPattern != nil
        scopePopup.item(at: 1)?.isEnabled = hasExactPath
        if !hasExactPath { scopePopup.selectItem(at: 0) }
        let exact = scopePopup.indexOfSelectedItem == 1 && hasExactPath
        let scope = exact ? draft.exactPathPattern ?? "/" : L10n.text("любой путь")
        previewLabel.stringValue = [
            L10n.format("Сайт: %@", draft.host),
            L10n.format("Путь в ссылке: %@", draft.path),
            L10n.format("Правило сработает: %@", scope)
        ].joined(separator: "\n")
        styleContinueButton()
    }

    /// Акцентная заливка только у доступной кнопки. Выключенная primary-кнопка
    /// должна выглядеть выключенной, а не синей с почти невидимым заголовком.
    private func styleContinueButton() {
        let enabled = continueButton.isEnabled
        continueButton.bezelColor = enabled ? .controlAccentColor : nil
        continueButton.attributedTitle = NSAttributedString(
            string: continueButton.title,
            attributes: [.foregroundColor: enabled ? NSColor.white : NSColor.labelColor,
                         .font: NSFont.systemFont(ofSize: 13, weight: .medium)]
        )
    }

    @objc private func continueTapped() {
        guard let draft else { return }
        let exact = scopePopup.indexOfSelectedItem == 1
        finish(.draft(draft, pathPattern: exact ? draft.exactPathPattern : nil))
    }

    @objc private func manualTapped() { finish(.manual) }
    @objc private func cancelTapped() { finish(.cancel) }

    private func finish(_ result: QuickAddResult) {
        guard let sheet, let completion else { return }
        let callback = completion
        self.completion = nil
        self.sheet = nil
        (sheet.sheetParent ?? NSApp.mainWindow)?.endSheet(sheet)
        sheet.orderOut(nil)
        callback(result)
    }
}
