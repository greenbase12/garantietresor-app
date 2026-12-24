import SwiftUI

/// Offline lesbare Datenschutzerklärung direkt in der App (plus externer Link für App Store Connect).
struct PrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(String(localized: "Deine Daten gehören dir"))
                        .font(.title2.bold())

                    policyBlock(
                        title: String(localized: "1. Lokale Speicherung"),
                        body: String(localized: "Alle von dir erfassten Produktdaten, Seriennummern, Notizen sowie gescannten Kassenbons und PDF-Rechnungen werden ausschließlich lokal auf deinem Gerät gespeichert. Es gibt keinen eigenen Server und keinen Benutzerkonto-Zwang.")
                    )

                    policyBlock(
                        title: String(localized: "2. Offline-Texterkennung (OCR)"),
                        body: String(localized: "Die automatische Erkennung von Händler, Kaufdatum und Kaufpreis erfolgt vollständig lokal über Apples Vision-Framework. Keine Bilder oder Texte werden an Dritte übertragen.")
                    )

                    policyBlock(
                        title: String(localized: "3. Optionaler iCloud-Sync"),
                        body: String(localized: "Wenn du in den Einstellungen die iCloud-Synchronisation aktivierst, werden deine Daten über dein persönliches, verschlüsseltes Apple-iCloud-Konto (CloudKit Private Database) zwischen deinen eigenen Geräten abgeglichen. Der Entwickler hat keinen Zugriff auf diese Daten.")
                    )

                    policyBlock(
                        title: String(localized: "4. Kein Tracking & keine Werbung"),
                        body: String(localized: "GarantieTresor verwendet keine Analyse-SDKs, keine Werbenetzwerke und kein geräteübergreifendes Tracking. In-App-Käufe werden ausschließlich über Apples StoreKit abgewickelt.")
                    )

                    policyBlock(
                        title: String(localized: "5. Berechtigungen"),
                        body: String(localized: "Kamera, Fotomediathek und lokale Mitteilungen werden nur genutzt, wenn du die jeweilige Funktion aktiv verwendest, und können jederzeit in den iOS-Einstellungen widerrufen werden.")
                    )

                    Divider()

                    Link(destination: AppConfiguration.privacyPolicyURL) {
                        Label(String(localized: "Online-Datenschutzerklärung öffnen"), systemImage: "safari")
                            .font(.subheadline.weight(.medium))
                    }
                }
                .padding(20)
            }
            .navigationTitle(String(localized: "Datenschutz"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Fertig")) {
                        dismiss()
                    }
                }
            }
        }
    }

    private func policyBlock(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
