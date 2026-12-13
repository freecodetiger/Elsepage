import Foundation

/// Chinese-first app date formatting. User-facing UI must not depend on the
/// device's system language to decide whether months render as English names.
public enum ElsepageDateFormat {
    public static let zhHans = Locale(identifier: "zh_Hans_CN")

    public static func monthTitle(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().year().month(.wide).locale(zhHans))
    }

    public static func shortDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().month().day().locale(zhHans))
    }

    public static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().month().day().hour().minute().locale(zhHans))
    }

    public static func yearMonthDay(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().year().month().day().locale(zhHans))
    }

    public static func yearMonth(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().year().month(.wide).locale(zhHans))
    }

    // MARK: - Compact Swiss numeric formats (low-Hanzi-density visual chrome;
    // pair with the Chinese formatters above for VoiceOver accessibility labels).

    /// "2026 · 12" for month section dividers without repeating 年 / 月.
    public static func compactYearMonth(_ date: Date) -> String {
        let components = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        guard let year = components.year, let month = components.month else { return monthTitle(date) }
        return String(format: "%04d · %02d", year, month)
    }

    /// "12.14" for card-level metadata without repeating 月 / 日.
    public static func compactMonthDay(_ date: Date) -> String {
        let components = Calendar(identifier: .gregorian).dateComponents([.month, .day], from: date)
        guard let month = components.month, let day = components.day else { return shortDate(date) }
        return String(format: "%02d.%02d", month, day)
    }

    /// "2026.12.14" for detail view headers.
    public static func compactFullDate(_ date: Date) -> String {
        let components = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month, let day = components.day else {
            return yearMonthDay(date)
        }
        return String(format: "%04d.%02d.%02d", year, month, day)
    }
}
