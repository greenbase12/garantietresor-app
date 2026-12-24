# GarantieTresor ohne Mac in den App Store bringen (komplett für greenbase.ch vorkonfiguriert)

Alle Projektdateien sind bereits fertig auf deine Werte eingestellt:
- **Bundle-ID:** `ch.greenbase.garantietresor`
- **In-App-Kauf Produkt-ID (Pro):** `ch.greenbase.garantietresor.pro`
- **Support-E-Mail:** `info@greenbase.ch`
- **GitHub-Repository:** `https://github.com/greenbase12/garantietresor-app`
- **Support-URL (GitHub Pages):** `https://greenbase12.github.io/garantietresor-app/`
- **Datenschutz-URL (GitHub Pages):** `https://greenbase12.github.io/garantietresor-app/datenschutz.html`

---

## Schritt 1: Projekt auf GitHub hochladen (funktioniert direkt im Browser – ohne Git-Installation!)

1. Öffne [github.com/new](https://github.com/new) (du bist ja bereits eingeloggt).
2. Name: **`garantietresor-app`**, Sichtbarkeit: **Public** (für gratis GitHub Pages) oder **Private** → klicke **Create repository**.
3. Klicke auf der neuen Repo-Seite auf **„uploading an existing file“**.
4. Öffne auf deinem Windows-PC den Ordner `c:\Users\ali.shabani\.gemini\GarantieAPP` und ziehe einfach diese 4 Elemente per Drag & Drop ins Browserfenster:
   - Ordner **`GarantieTresor`**
   - Ordner **`docs`**
   - Datei **`codemagic.yaml`**
   - Datei **`.gitignore`**
5. Klicke unten auf **Commit changes**.
6. **Datenschutz- & Support-Seite online stellen (eine von 2 Optionen):**
   - **Option A (über deine Domain `greenbase.ch`):** Lade den Inhalt von `docs/` (`index.html`, `datenschutz.html`, `icon.png`) auf `https://greenbase.ch/garantietresor/` hoch → fertig, die URL stimmt bereits exakt!
   - **Option B (kostenlos über GitHub Pages):** Im GitHub-Repo → **Settings → Pages → Branch: `main` → Folder: `/docs` → Save**. Danach in `GarantieTresor/App/AppConfiguration.swift` die Zeile `privacyPolicyURL` direkt auf GitHub im Browser auf `https://<DEIN-GITHUB-NAME>.github.io/garantietresor-app/datenschutz.html` ändern.

---

## Schritt 2: App & API Key bei Apple anlegen (im Browser)

1. **Bundle-ID anlegen:**
   - [developer.apple.com/account/resources/identifiers](https://developer.apple.com/account/resources/identifiers/list) → **+** → **App IDs → App** → Bundle ID: **`ch.greenbase.garantietresor`** → Register.
   *(Hinweis: `GarantieTresor.entitlements` ist bewusst leer vorkonfiguriert, damit dein erster TestFlight-Build ohne CloudKit-Zertifikatsfehler sofort durchläuft. Sobald du später iCloud-Sync aktivieren willst, hake hier „iCloud (CloudKit)“ mit Container `iCloud.ch.greenbase.garantietresor` an und übernimm `GarantieTresor.cloudkit.entitlements`.)*
2. **App in App Store Connect anlegen:**
   - [appstoreconnect.apple.com](https://appstoreconnect.apple.com) → **Meine Apps → + → Neue App**
   - Plattform: **iOS**, Name: **GarantieTresor**, Sprache: **Deutsch**, Bundle-ID: **`ch.greenbase.garantietresor`**, SKU: `GARANTIETRESOR-001`.
3. **In-App-Kauf (Pro) anlegen:**
   - In deiner App → **Monetarisierung → In-App-Käufe → + → Nicht verbrauchbar (Non-Consumable)**
   - Produkt-ID exakt: **`ch.greenbase.garantietresor.pro`**, Preis z. B. **4,99 CHF / 4,99 €**, deutsche & englische Beschreibung eintragen.
4. **App Store Connect API Key erstellen:**
   - App Store Connect → **Benutzer und Zugriffe → Integrationen → App Store Connect API → +**
   - Name: `Codemagic`, Rolle: **App Manager** → `.p8`-Datei herunterladen und **Issuer ID** + **Key ID** notieren.

---

## Schritt 3: Kostenlosen macOS-Build bei Codemagic starten (5 Minuten)

1. Auf [codemagic.io](https://codemagic.io) mit GitHub anmelden (500 kostenlose macOS-Minuten/Monat).
2. **Teams → Personal Account → Integrations → Developer Portal → Connect:**
   - Name exakt: **`AppStoreConnectKey`**
   - **Issuer ID**, **Key ID** und `.p8`-Datei hochladen → **Save**.
3. **Add application** → GitHub-Repo **`garantietresor-app`** wählen → Typ: **`codemagic.yaml`**.
4. **Start new build** → Workflow **`ios-testflight-release`** starten!
5. Codemagic baut deine App automatisch auf einem Mac mini M2, signiert sie mit deinem Apple-Developer-Account und lädt sie direkt in **TestFlight** hoch.

---

## Schritt 4: Auf dem iPhone testen & einreichen

1. **TestFlight** auf deinem iPhone öffnen → **GarantieTresor** installieren & testen.
2. 5 Screenshots direkt auf dem iPhone aufnehmen und in App Store Connect hochladen.
3. In App Store Connect (Version **1.0**): Build auswählen, In-App-Kauf `ch.greenbase.garantietresor.pro` verknüpfen, Datenschutz-URL & Support-URL eintragen, App-Datenschutz auf *„Daten werden nicht erhoben“* setzen, Review-Notizen aus `GarantieTresor/APP_STORE_CHECKLIST.md` einfügen → **Zur Prüfung einreichen**!
