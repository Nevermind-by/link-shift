import Foundation

/// Переносит пользовательские данные из каталогов прежнего имени.
/// Копирует только известные файлы, не перезаписывает новые и не удаляет старое:
/// прежняя версия остаётся рабочим откатом.
enum StorageMigration {
    static let currentName = "LinkShift"
    static let legacyName = "LinkSwitch"
    private static let dataFiles = ["rules.json", "settings.json"]

    static func migrateLegacyDataIfNeeded(fileManager: FileManager = .default) {
        guard let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        migrate(fileManager: fileManager,
                legacyDataDirectory: library.appendingPathComponent("Application Support/LinkSwitch", isDirectory: true),
                dataDirectory: library.appendingPathComponent("Application Support/LinkShift", isDirectory: true),
                legacyLogURL: library.appendingPathComponent("Logs/LinkSwitch.log"),
                logURL: library.appendingPathComponent("Logs/LinkShift.log"))
    }

    /// Отдельные каталоги параметрами позволяют проверить перенос без чтения
    /// настоящих правил и журналов пользователя.
    static func migrate(fileManager: FileManager,
                        legacyDataDirectory: URL,
                        dataDirectory: URL,
                        legacyLogURL: URL,
                        logURL: URL) {
        if fileManager.fileExists(atPath: legacyDataDirectory.path) {
            for name in dataFiles {
                copyIfMissing(fileManager,
                              from: legacyDataDirectory.appendingPathComponent(name),
                              to: dataDirectory.appendingPathComponent(name))
            }
        }
        copyIfMissing(fileManager, from: legacyLogURL, to: logURL)
    }

    private static func copyIfMissing(_ fileManager: FileManager, from source: URL, to destination: URL) {
        guard fileManager.fileExists(atPath: source.path),
              !fileManager.fileExists(atPath: destination.path) else { return }
        do {
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            // Перенос повторяется при следующем запуске. Старые файлы не тронуты,
            // а отсутствие нового файла не маскируется пустым сохранением.
        }
    }
}
