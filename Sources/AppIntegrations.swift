import AppKit

/// Явно проверенная интеграция сайта с приложением.
/// Универсальной подстановки схемы по имени приложения больше нет: она давала
/// правдоподобный, но неработающий deep link для незнакомых приложений.
struct AppIntegration: Equatable {
    let bundleID: String
    let name: String
    let urlScheme: String
}

enum AppIntegrations {
    /// Linear разбирает `linear://linear.app/<путь>`: проверено в его основном
    /// процессе, который снимает префикс `linear.app/` и открывает внутренний путь.
    static let supported = [
        AppIntegration(bundleID: "com.linear", name: "Linear", urlScheme: "linear")
    ]

    static func integration(for bundleID: String) -> AppIntegration? {
        supported.first { $0.bundleID == bundleID }
    }

    /// Только установленные и явно поддерживаемые приложения.
    static func installed() -> [AppIntegration] {
        supported.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil
        }
    }

    /// Совпадает ли сохранённое правило с проверенным адаптером.
    static func isSupported(_ destination: Destination) -> Bool {
        guard destination.kind == .application,
              let integration = integration(for: destination.bundleID) else { return false }
        return destination.urlScheme == integration.urlScheme
    }

    static func isAvailable(_ destination: Destination) -> Bool {
        guard isSupported(destination) else { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: destination.bundleID) != nil
    }
}
