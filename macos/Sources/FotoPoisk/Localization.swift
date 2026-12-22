import Foundation

private let prefersRussian = Locale.preferredLanguages.first?.hasPrefix("ru") == true

/// Интерфейс на двух языках: русский, если он первый в настройках системы, иначе английский.
func L(_ russian: String, _ english: String) -> String { prefersRussian ? russian : english }
