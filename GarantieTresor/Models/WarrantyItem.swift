import Foundation
import SwiftData

/// Haupt-Entity eines gespeicherten Produkts mit Garantiedaten.
/// Alle Felder erfüllen die SwiftData + CloudKit-Anforderungen (keine Unique-Constraints,
/// Default-Werte für alle non-optional Properties, optionale Relationship).
@Model
final class WarrantyItem {
    var id: UUID = UUID()
    var productName: String = ""
    var categoryRaw: String = WarrantyCategory.electronics.rawValue
    var merchantName: String = ""

    var purchaseDate: Date = Date()
    /// `nil`, wenn der Nutzer ein benutzerdefiniertes Enddatum gewählt hat
    var warrantyDurationMonths: Int? = 24
    /// Direkt persistiert für schnelles Sortieren/Filtern per SwiftData `@Query`
    var warrantyEndDate: Date = Date()
    var returnDeadline: Date? = nil

    var priceAmount: Decimal? = nil
    var currencyCode: String = "EUR"
    var serialNumber: String = ""
    var notes: String = ""

    /// Erkannter OCR-Text des Belegs für lokale Volltextsuche
    var ocrExtractedText: String = ""

    /// Erinnerungs-Konfiguration (CloudKit-sicher als CSV, z. B. "30,7,1")
    var remindersEnabled: Bool = true
    var reminderOffsetsCSV: String = "30,7,1"
    var returnReminderEnabled: Bool = true

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \ReceiptAttachment.warrantyItem)
    var attachments: [ReceiptAttachment]? = []

    init(
        id: UUID = UUID(),
        productName: String,
        category: WarrantyCategory = .electronics,
        merchantName: String = "",
        purchaseDate: Date = Date(),
        warrantyDurationMonths: Int? = AppConfiguration.defaultWarrantyMonths,
        warrantyEndDate: Date? = nil,
        returnDeadline: Date? = nil,
        priceAmount: Decimal? = nil,
        currencyCode: String = Locale.current.currency?.identifier ?? "EUR",
        serialNumber: String = "",
        notes: String = "",
        ocrExtractedText: String = "",
        remindersEnabled: Bool = true,
        reminderOffsetsDays: [Int] = AppConfiguration.defaultReminderOffsetsDays,
        returnReminderEnabled: Bool = true
    ) {
        self.id = id
        self.productName = productName
        self.categoryRaw = category.rawValue
        self.merchantName = merchantName
        self.purchaseDate = purchaseDate
        self.warrantyDurationMonths = warrantyDurationMonths
        self.warrantyEndDate = warrantyEndDate
            ?? purchaseDate.addingMonths(warrantyDurationMonths ?? AppConfiguration.defaultWarrantyMonths)
        self.returnDeadline = returnDeadline
        self.priceAmount = priceAmount
        self.currencyCode = currencyCode
        self.serialNumber = serialNumber
        self.notes = notes
        self.ocrExtractedText = ocrExtractedText
        self.remindersEnabled = remindersEnabled
        self.reminderOffsetsCSV = Self.encodeReminderOffsets(reminderOffsetsDays)
        self.returnReminderEnabled = returnReminderEnabled
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - Computed Properties & Domain-Helfer

extension WarrantyItem {
    var category: WarrantyCategory {
        get { WarrantyCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    var reminderOffsetsDays: [Int] {
        get { Self.decodeReminderOffsets(reminderOffsetsCSV) }
        set { reminderOffsetsCSV = Self.encodeReminderOffsets(newValue) }
    }

    var sortedAttachments: [ReceiptAttachment] {
        (attachments ?? []).sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            return lhs.createdAt < rhs.createdAt
        }
    }

    var formattedPrice: String? {
        CurrencyFormatter.string(from: priceAmount, currencyCode: currencyCode)
    }

    func daysRemaining(from referenceDate: Date = Date(), calendar: Calendar = .current) -> Int {
        referenceDate.calendarDays(until: warrantyEndDate, calendar: calendar)
    }

    func returnDaysRemaining(from referenceDate: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let returnDeadline else { return nil }
        return referenceDate.calendarDays(until: returnDeadline, calendar: calendar)
    }

    func status(
        expiringThresholdDays: Int = AppConfiguration.defaultExpiringSoonThresholdDays,
        from referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> WarrantyStatus {
        let days = daysRemaining(from: referenceDate, calendar: calendar)
        if days < 0 { return .expired }
        if days <= expiringThresholdDays { return .expiringSoon }
        return .active
    }

    /// Beschreibung der Resttage für UI & VoiceOver.
    func remainingDaysLabel(from referenceDate: Date = Date(), calendar: Calendar = .current) -> String {
        let days = daysRemaining(from: referenceDate, calendar: calendar)
        switch days {
        case ..<0:
            let pastDays = abs(days)
            return pastDays == 1
                ? String(localized: "Vor 1 Tag abgelaufen")
                : String(localized: "Vor \(pastDays) Tagen abgelaufen")
        case 0:
            return String(localized: "Läuft heute ab")
        case 1:
            return String(localized: "Noch 1 Tag")
        default:
            return String(localized: "Noch \(days) Tage")
        }
    }

    static func encodeReminderOffsets(_ offsets: [Int]) -> String {
        Array(Set(offsets.filter { $0 >= 0 }))
            .sorted(by: >)
            .map(String.init)
            .joined(separator: ",")
    }

    static func decodeReminderOffsets(_ csv: String) -> [Int] {
        csv.split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { $0 >= 0 }
            .sorted(by: >)
    }
}
