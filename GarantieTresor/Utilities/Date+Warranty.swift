import Foundation

extension Date {
    /// Berechnet ein neues Datum durch Hinzufügen von Monaten (kalendersicher, inkl. Schaltjahre).
    func addingMonths(_ months: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .month, value: months, to: self) ?? self
    }

    /// Berechnet ein neues Datum durch Hinzufügen von Tagen.
    func addingDays(_ days: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: days, to: self) ?? self
    }

    /// Liefert die Differenz in ganzen Kalendertagen von `self` bis `targetDate`.
    /// Positiv = liegt in der Zukunft, 0 = heute, negativ = abgelaufen.
    func calendarDays(until targetDate: Date, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: self)
        let end = calendar.startOfDay(for: targetDate)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    /// Setzt die Uhrzeit eines Datums (z. B. 09:00 Uhr für lokale Benachrichtigungen).
    func atTime(hour: Int, minute: Int, calendar: Calendar = .current) -> Date {
        calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: self
        ) ?? self
    }
}
