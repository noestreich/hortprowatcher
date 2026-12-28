# HortPRO Watcher

Menüleisten-App für macOS, die das [HortPRO Eltern-Portal](https://elternportal.hortpro.de)
im Auge behält und per iMessage, E-Mail oder Pushover Bescheid gibt — wenn das Kind sich
an- oder abmeldet, wenn eine Nachricht vom Hort kommt, wenn ein Aushang oder eine
Abfrage auftaucht. Auf Wunsch meldet es auch die Benachrichtigungen eines
**iServ-Schulservers**, etwa neue Elternbriefe.

Reines Swift/SwiftUI. Keine Abhängigkeiten, kein Xcode-Projekt, kein Paketmanager
— nur die Standard-Frameworks und `swift build`.

Der Schulranzen in der Menüleiste ist gefüllt, solange dein Kind angemeldet ist.

![Menüleisten-Panel mit Anwesenheitsstatus, darunter das Verlaufsfenster mit allen Ereignissen und den benachrichtigten Empfängern](docs/screenshot.png)

## Voraussetzungen

macOS 14 oder neuer, Xcode-Kommandozeilenwerkzeuge (`xcode-select --install`).
Entwickelt und getestet unter macOS 26 mit Swift 6.3.

## Bauen und installieren

```bash
git clone https://github.com/noestreich/hortprowatcher.git
cd hortprowatcher
./build.sh --install
```

Baut nach `dist/`, kopiert nach `/Applications` und startet die App. Ohne
`--install` bleibt es beim Bundle in `dist/`.

Dann: auf den Schulranzen klicken → **Einstellungen**.

## Signierten, notarisierten Release bauen

```bash
./build.sh --release
```

Signiert mit „Developer ID Application" inklusive Hardened Runtime und sicherem
Zeitstempel, reicht bei Apple ein, wartet auf das Ergebnis, heftet das Ticket an
und legt `dist/HortPRO Watcher-<version>.zip` ab. Danach läuft die App auf
fremden Macs ohne Gatekeeper-Warnung.

Voraussetzung ist ein Developer-ID-Zertifikat und ein einmalig gespeichertes
notarytool-Profil:

```bash
xcrun notarytool store-credentials "MeinProfil" --apple-id "du@example.com" --team-id "ABCDE12345"
```

Der Befehl fragt das app-spezifische Passwort ab und legt es im Schlüsselbund
ab — danach wird es nie wieder gebraucht. Profil- und Zertifikatsnamen lassen
sich überschreiben:

```bash
HORTPRO_NOTARY_PROFILE="MeinProfil" HORTPRO_DEV_ID="Developer ID Application: … (…)" ./build.sh --release
```

Weil eine Developer-ID-Signatur über Builds hinweg stabil bleibt, verschwinden
damit auch die wiederkehrenden Schlüsselbund- und Automation-Abfragen.

## Wiederkehrende Schlüsselbund-Abfragen abstellen

Der Schlüsselbund erlaubt Zugriff anhand der **Code-Signatur**. Eine Ad-hoc-Signatur
(`codesign --sign -`) ist bei jedem Build eine andere — macOS hält die App danach
für ein fremdes Programm und fragt erneut nach dem Schlüsselbund-Passwort. Dasselbe
gilt für die Automation-Berechtigung der Nachrichten-App.

Wer öfter neu baut, legt sich einmalig eine stabile Identität an:

1. **Schlüsselbundverwaltung** öffnen
2. Menü *Schlüsselbundverwaltung → Zertifikatsassistent → Zertifikat erstellen…*
3. Name: `HortPRO Watcher Self-Signed`
   Identitätstyp: *Selbstsigniertes Root-Zertifikat*
   Zertifikatstyp: **Codesignatur**
4. Erstellen, fertig

`build.sh` findet das Zertifikat ab dann von selbst. Alternativ eine andere
Identität erzwingen:

```bash
HORTPRO_SIGN_IDENTITY="Meine Identität" ./build.sh --install
```

Danach beim nächsten Schlüsselbund-Dialog einmal **„Immer erlauben"** wählen — das
hält dann über Neubauten hinweg.

## Was drin ist

**HortPRO** — E-Mail und Passwort fürs Eltern-Portal. Das Passwort landet im
Schlüsselbund, nie in den Einstellungen. „Anmelden und prüfen" meldet an und
macht sofort einen Testlauf. Die Portal-Sitzung hält bis zu acht Wochen und
verlängert sich bei jeder Abfrage — das Passwort wird danach praktisch nie
wieder gebraucht.

**iServ** (optional) — Server, Account und Passwort des Schulservers. Gemeldet
wird, was dort an der Glocke neu auftaucht. Die App liest nur und markiert nichts
als gelesen. Lehnt der Server die Anmeldung ab, probiert sie es nicht von selbst
weiter, um das Konto nicht zu sperren. Konten mit Zwei-Faktor-Code gehen nicht.
Unter *Abfrage* lässt sich jede Art einzeln stummschalten; die Liste füllt sich
selbst, sobald eine neue Art zum ersten Mal auftaucht.

**Benachrichtigung** — beliebig viele iMessage-Empfänger. Deutsche Rufnummern
werden automatisch nach `+49…` umgeschrieben, weil iMessage die Nationalform
nicht zuverlässig auflöst. E-Mails gehen über Apple Mail raus. Optional zusätzlich Pushover (User Key + API Token,
Token ebenfalls im Schlüsselbund) und lokale Mac-Mitteilungen — ein
Klick darauf öffnet den Elternbrief beziehungsweise das Eltern-Portal im Browser. „Testnachricht
an alle Empfänger senden" meldet pro Kanal zurück, ob es geklappt hat.

**Abfrage** — Intervall von 1 bis 120 Minuten, wirkt sofort ohne Neustart.
Zeitfenster (Standard Mo–Fr 6:30–19:00), damit nachts nicht sinnlos gepollt
wird. Einzeln abschaltbar: An-/Abmeldung, Nachrichten, Aushänge, Abfragen.
Dazu „Beim Anmelden starten".

**Verlauf** — jedes Ereignis mit Zeitstempel, Kind, Details und — der eigentliche
Punkt — **wem es zugestellt wurde**. Fehlgeschlagene Zustellungen stehen rot
daneben, statt still zu verschwinden. Filterleiste nach Ereignisart, Volltextsuche.

## Wie die An-/Abmeldung erkannt wird

Das Portal führt zu jedem Tag einen `presence`-Eintrag. Solange `date_end`
leer ist, ist das Kind da. Sobald der Hort abmeldet, füllt der Server `date_end`
und `duration`. Die App vergleicht bei jeder Abfrage gegen den gemerkten Zustand:

- Eintrag neu und offen → **angekommen**
- Eintrag war offen, hat jetzt ein Ende → **abgemeldet**, mit Uhrzeit und Dauer
- Eintrag neu und bereits geschlossen → trotzdem **abgemeldet**, damit ein
  zwischen zwei Abfragen komplett durchgelaufener Tag nicht stumm durchfällt

Der **erste Lauf meldet bewusst nichts** — er merkt sich nur den Ausgangszustand.
Sonst kämen alle 121 historischen Anwesenheiten auf einmal an. Über „Gemerkten
Zustand zurücksetzen" lässt sich das jederzeit wiederherstellen.

## Ablage

| Pfad | Inhalt |
|---|---|
| Schlüsselbund `de.hortpro.watch` | Portal- und iServ-Passwort, Pushover-Token |
| `~/Library/Application Support/HortProWatch/cookies.json` | Sitzung HortPRO |
| `~/Library/Application Support/HortProWatch/iserv-cookies.json` | Sitzung iServ |
| `~/Library/Application Support/HortProWatch/state.json` | gemerkter Stand |
| `~/Library/Application Support/HortProWatch/log.json` | Verlauf |
| `UserDefaults de.hortpro.watch` | übrige Einstellungen |

## Aufbau

```
Sources/HortProWatch/
  App.swift                  Szenen: MenuBarExtra + zwei Fenster
  Support/Keychain.swift     Schlüsselbund, Ablagepfade
  Model/Models.swift         API-Typen, Envelope, Page
  Model/AppSettings.swift    Einstellungen, Zeitfensterlogik
  Model/LogStore.swift       Verlauf, persistiert
  Service/PortalClient.swift Actor, URLSession, Cookie-Persistenz
  Service/IServClient.swift  Actor, Anmeldung und Benachrichtigungen von iServ
  Service/Notifier.swift     iMessage und Mail (osascript), Pushover, Mitteilung
  Service/Watcher.swift      Poll-Schleife und Diff-Logik
  UI/                        Menüpanel, Einstellungen, Verlauf
```

## Grenzen

- Die Portal-API ist **inoffiziell** (siehe `../API-RECON.md`). Feldnamen können
  sich mit jedem Release ändern; Fehler landen sichtbar im Verlauf.
- Der Mac muss laufen und wach sein. Im Ruhezustand pollt niemand.
- iMessage braucht eine laufende, angemeldete Messages.app. Beim ersten Versand
  fragt macOS nach der Automation-Berechtigung — einmal erlauben. Die App ist
  ad-hoc signiert, damit diese Berechtigung Neubauten überlebt.
- Auflösung = Intervall. Bei 5 Minuten ist die Abmeldemeldung bis zu 5 Minuten alt.

## Hinweis

Inoffizielles Privatprojekt ohne Verbindung zu AVI.DAT GmbH, HortPRO oder IServ. Die
verwendete Schnittstelle wurde aus dem öffentlich ausgelieferten JavaScript-Bundle
der Weboberfläche rekonstruiert; sie ist nicht dokumentiert und kann sich jederzeit
ändern. Nutzung auf eigene Verantwortung und nur mit dem eigenen Zugang.

## Lizenz

MIT — siehe [LICENSE](LICENSE).
