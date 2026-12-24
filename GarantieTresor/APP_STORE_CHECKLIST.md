# App Store Connect & Release-Checkliste – GarantieTresor

Diese Checkliste begleitet dich vom Öffnen in Xcode bis zur erfolgreichen Freigabe im Apple App Store.

---

## 1. Einrichtung in Xcode (einmalig)

1. **Neues iOS-App-Projekt anlegen:**
   - Template: *iOS → App*, Interface: *SwiftUI*, Storage: *None* (wir bringen den eigenen `ModelContainer` in `GarantieTresorApp.swift` mit), Minimum Deployments: **iOS 17.0**.
   - Alle Ordner aus `GarantieTresor/` (`App`, `Models`, `Services`, `ViewModels`, `Views`, `Utilities`, `Resources`) in das Target ziehen; `Tests/` in das Unit-Test-Target.
2. **Info.plist & Privacy Manifest prüfen:**
   - Werte aus `Resources/Info.plist` (`NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `ITSAppUsesNonExemptEncryption = false`) in den Target-Einstellungen (*Info*) hinterlegen.
   - Sicherstellen, dass `Resources/PrivacyInfo.xcprivacy` im Haupt-Target unter *Copy Bundle Resources* enthalten ist.
3. **StoreKit 2 lokal testen:**
   - In Xcode: *Product → Scheme → Edit Scheme → Run → Options → StoreKit Configuration* → **`GarantieTresor.storekit`** auswählen.
   - Im Simulator testen: Kauf, Abbruch, „Käufe wiederherstellen“ und „Offline / Load Products Error“ (über *Debug → StoreKit → Manage Transactions*).
4. **Optional: iCloud / CloudKit aktivieren:**
   - Unter *Signing & Capabilities → + Capability*: **iCloud** hinzufügen → **CloudKit** anhaken → Container-ID (`iCloud.com.<deine-domain>.garantietresor`) anlegen und in `GarantieTresor.entitlements` sowie App Store Connect abgleichen.
   - Zusätzlich **Background Modes → Remote notifications** aktivieren, damit CloudKit-Änderungen zuverlässig synchronisieren.
5. **Eigene Platzhalter vor dem Release ersetzen:**
   - `AppConfiguration.swift`: `proProductID`, `supportEmail`, `privacyPolicyURL` auf deine eigene Bundle-ID und Domain anpassen (URL muss öffentlich ohne Login erreichbar sein!).

---

## 2. App Store Connect: In-App-Kauf & Metadaten

- **In-App-Kauf (Non-Consumable):**
  - Produkt-ID identisch zu `AppConfiguration.proProductID` (z. B. `com.garantietresor.pro`).
  - Referenzname: `GarantieTresor Pro Lifetime`.
  - Lokalisierungen (DE & EN) + Review-Screenshot (Screenshot der `PaywallView`) hochladen.
  - **Wichtig:** Beim ersten Release den In-App-Kauf auf der App-Versionsseite unter *In-App-Käufe und Abonnements* mit der App-Version verknüpfen!
- **Altersfreigabe:** `4+` (keine nutzergenerierten öffentlichen Inhalte, keine Werbung).
- **Export Compliance:** Durch `ITSAppUsesNonExemptEncryption = false` nutzt die App ausschließlich Standard-iOS-Verschlüsselung (HTTPS / Data Protection).

---

## 3. App-Datenschutz-Angaben („App Privacy Nutrition Label“)

Da GarantieTresor **kein eigenes Backend**, **keine Analytics/Tracking-SDKs** und **keine Werbung** nutzt und optionaler iCloud-Sync ausschließlich über Apples private CloudKit-Datenbank läuft:

- Frage *„Erfassen Sie oder Ihre Drittanbieter-Partner Daten aus dieser App?“*:
  - **Nein, wir erfassen keine Daten aus dieser App.** *(Data Not Collected)*
- Hinweis: Falls du später ein Crash-Reporting-SDK (z. B. Sentry/Firebase) ergänzt, muss diese Angabe entsprechend aktualisiert werden.

---

## 4. Review-Notizen für den Apple-Prüfer (Copy & Paste)

> **App Review Notes (English – empfohlen für schnellere Prüfung):**
>
> Thank you for reviewing GarantieTresor.
>
> - **No Login Required:** All data is stored locally on-device using SwiftData and compressed files in the app container. Optional iCloud sync uses the user's private CloudKit database only.
> - **Testing Scan & Offline OCR:** Tap the "+" button in the top right to add a receipt via camera scan (`VNDocumentCameraViewController`), photo library (`PhotosPicker`), or PDF import (`fileImporter`). Vision text recognition runs completely offline on-device and suggests merchant, purchase date, price, and serial number.
> - **Testing In-App Purchase ("GarantieTresor Pro", Non-Consumable):**
>   1. Open **Einstellungen (Settings) → Auf Pro upgraden**, OR
>   2. Open any item's detail view and tap **Als Garantiefall-PDF exportieren**, OR
>   3. Add more than 8 items to trigger the Pro upgrade sheet.
> - **Restore Purchases:** Available directly on the Paywall and in **Einstellungen → Käufe wiederherstellen**.

---

## 5. Screenshot-Empfehlungen (iPhone 6.9" / 6.7")

Verwende 5 aufgeräumte Screenshots mit realistischen, sympathischen Beispieldaten (z. B. *MacBook Air*, *Espressomaschine*, *E-Bike*, *Kopfhörer*, *Waschmaschine*) – 1 kurze Headline oben, darunter das echte iPhone-UI:

1. **Übersicht (Dashboard):** „Alle Garantien im Blick“ – zeigt Status-Karten (Aktiv / Bald fällig / Abgelaufen), Kategorie-Chips und Resttage.
2. **Scan & Offline-OCR:** „Beleg scannen – Datum & Preis automatisch erkannt“ – zeigt `AddEditWarrantyView` mit dem eingeblendeten `OCRSuggestionBanner`.
3. **Detailansicht & Vollbild-Zoom:** „Kassenbon & Seriennummer sofort griffbereit“ – zeigt `WarrantyDetailView` oder `DocumentZoomView`.
4. **Erinnerungen:** „Rechtzeitig erinnert vor Ablauf“ – zeigt Erinnerungs-Auswahl (30 / 7 / 1 Tag) oder eine simulierte lokale Push-Benachrichtigung.
5. **Privatsphäre & Pro-Export:** „100 % lokal. Kein Abo. PDF-Export im Garantiefall.“ – zeigt den sauberen Garantiefall-PDF-Export oder Einstellungen mit Datenschutz-Fokus.

---

## 6. Datenschutz-Text-Entwurf (für deine Website)

> *Hinweis: Dies ist ein praxisbewährter Entwurf für Einzelentwickler (keine Rechtsberatung). Bitte die Angaben in eckigen Klammern vor Veröffentlichung ausfüllen.*

### Datenschutzerklärung für die iOS-App „GarantieTresor“

**1. Verantwortlicher**  
[Dein Vor- und Nachname]  
[Straße, Hausnummer, PLZ, Ort, Land]  
E-Mail: [support@deinedomain.de]

**2. Grundsatz: Lokale Datenspeicherung (Privacy by Design)**  
Die App „GarantieTresor“ speichert alle von dir eingegebenen Daten (Produktinformationen, Kaufdaten, Seriennummern, Notizen sowie gescannte Kassenbons, Fotos und PDF-Rechnungen) ausschließlich lokal auf deinem Endgerät. Es ist keine Registrierung erforderlich und es werden keine personenbezogenen Daten an Server des Entwicklers übertragen.

**3. Offline-Texterkennung (OCR)**  
Zur automatischen Erkennung von Händler, Kaufdatum, Betrag und Seriennummer nutzt die App Apples lokales Vision-Framework sowie PDFKit. Die Verarbeitung findet vollständig offline auf deinem Gerät statt.

**4. Optionaler iCloud-Sync (CloudKit)**  
Sofern du in den App-Einstellungen freiwillig die iCloud-Synchronisation aktivierst, werden deine Daten über dein persönliches Apple-iCloud-Konto (CloudKit Private Database) zwischen deinen eigenen Apple-Geräten synchronisiert. Die Verarbeitung erfolgt dabei durch Apple Inc. bzw. Apple Distribution International Ltd. gemäß den Datenschutzbestimmungen von Apple. Der Entwickler hat keinen Zugriff auf deine iCloud-Daten.

**5. Geräteberechtigungen**  
- **Kamera:** Wird ausschließlich genutzt, wenn du aktiv einen Beleg scannen möchtest.  
- **Fotomediathek:** Es werden nur Fotos verarbeitet, die du explizit über den System-Auswahldialog auswählst.  
- **Mitteilungen:** Werden ausschließlich für lokale Erinnerungen vor Ablauf deiner gespeicherten Garantie- oder Rückgabefristen genutzt.  
Alle Berechtigungen können jederzeit in den iOS-Systemeinstellungen widerrufen werden.

**6. In-App-Käufe (StoreKit)**  
Der optionale Einmalkauf „GarantieTresor Pro“ sowie die Wiederherstellung von Käufen werden ausschließlich über Apple (App Store / StoreKit) abgewickelt. Der Entwickler erhält hierbei keine Zahlungs- oder Kontodaten.

**7. Kein Tracking, keine Analyse-Tools, keine Werbung**  
Die App bindet keine Drittanbieter-Analyse-SDKs, keine Werbenetzwerke und kein Tracking ein.

**8. Datenexport und Löschung**  
Du kannst einzelne Einträge jederzeit in der App löschen (inklusive der zugehörigen Belegdateien und Erinnerungen) oder alle Einträge als JSON-Datei exportieren. Durch Deinstallation der App werden alle lokal gespeicherten Daten vollständig vom Gerät entfernt.

**9. Kontakt & Betroffenenrechte**  
Wenn du uns per E-Mail kontaktierst, verarbeiten wir deine Angaben ausschließlich zur Bearbeitung deiner Anfrage (Art. 6 Abs. 1 lit. b / f DSGVO). Du hast nach der DSGVO das Recht auf Auskunft, Berichtigung, Löschung, Einschränkung der Verarbeitung sowie Beschwerde bei einer Datenschutz-Aufsichtsbehörde.

*Stand: [Monat Jahr]*
