import XCTest
@testable import GarantieTresor

final class WarrantyStatusTests: XCTestCase {
    func testWarrantyStatusTransitions() {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15))!

        let activeItem = WarrantyItem(
            productName: "Laptop",
            purchaseDate: today,
            warrantyDurationMonths: 24,
            warrantyEndDate: today.addingDays(60, calendar: calendar)
        )
        XCTAssertEqual(activeItem.status(from: today, calendar: calendar), .active)
        XCTAssertEqual(activeItem.daysRemaining(from: today, calendar: calendar), 60)

        let expiringItem = WarrantyItem(
            productName: "Kaffeemaschine",
            purchaseDate: today.addingMonths(-23, calendar: calendar),
            warrantyDurationMonths: 24,
            warrantyEndDate: today.addingDays(15, calendar: calendar)
        )
        XCTAssertEqual(expiringItem.status(from: today, calendar: calendar), .expiringSoon)

        let expiredItem = WarrantyItem(
            productName: "Toaster",
            purchaseDate: today.addingMonths(-30, calendar: calendar),
            warrantyDurationMonths: 24,
            warrantyEndDate: today.addingDays(-1, calendar: calendar)
        )
        XCTAssertEqual(expiredItem.status(from: today, calendar: calendar), .expired)
        XCTAssertEqual(expiredItem.daysRemaining(from: today, calendar: calendar), -1)
    }

    func testReminderOffsetEncodingAndDeduplication() {
        let encoded = WarrantyItem.encodeReminderOffsets([7, 30, 1, 7, -5])
        XCTAssertEqual(encoded, "30,7,1")
        XCTAssertEqual(WarrantyItem.decodeReminderOffsets(encoded), [30, 7, 1])
    }
}
