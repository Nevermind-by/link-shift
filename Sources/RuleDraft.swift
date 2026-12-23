import Foundation

/// Разобранная ссылка для быстрого создания правила и проверки маршрута.
struct LinkDraft: Equatable {
    let url: URL
    let host: String
    let path: String

    /// Путь для шаблона: корень сайта означает «любой путь».
    var exactPathPattern: String? {
        path.isEmpty || path == "/" ? nil : path
    }
}

enum LinkDraftParser {
    static func parse(_ raw: String) -> LinkDraft? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let rawHost = url.host, !rawHost.isEmpty else { return nil }
        let host = Rule.normalizeHost(rawHost)
        guard !host.isEmpty, host != "*", !host.contains("*") else { return nil }
        return LinkDraft(url: url, host: host, path: url.path.isEmpty ? "/" : url.path)
    }
}
