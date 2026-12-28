#!/bin/bash
# Baut HortProWatch zu einem fertigen .app-Bundle.
#
#   ./build.sh             bauen nach dist/
#   ./build.sh --install   zusätzlich nach /Applications kopieren und starten
#   ./build.sh --release   mit Developer ID signieren, notarisieren, stapeln
#
# Für --release wird ein "Developer ID Application"-Zertifikat gebraucht sowie
# ein gespeichertes notarytool-Profil. Beides einmalig einrichten:
#   xcrun notarytool store-credentials "<Profil>" --apple-id "…" --team-id "…"
# Profilname überschreiben mit HORTPRO_NOTARY_PROFILE.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="HortPRO Watcher"
BUNDLE_ID="de.hortpro.watch"
VERSION="1.3"
DIST="dist"
APP="$DIST/$APP_NAME.app"
ZIP="$DIST/$APP_NAME-$VERSION.zip"
ENTITLEMENTS="HortProWatch.entitlements"
NOTARY_PROFILE="${HORTPRO_NOTARY_PROFILE:-Remacable}"

MODE="${1:-}"

# --------------------------------------------------------------------------- #
# Bauen
# --------------------------------------------------------------------------- #

echo "==> Kompiliere (release)"
swift build -c release

BINARY="$(swift build -c release --show-bin-path)/HortProWatch"
[ -f "$BINARY" ] || { echo "Binary nicht gefunden: $BINARY" >&2; exit 1; }

echo "==> Baue Bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>       <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>        <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>        <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key>           <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>    <string>14.0</string>

    <!-- Menüleisten-App: kein Dock-Symbol, kein Fenster beim Start -->
    <key>LSUIElement</key>               <true/>

    <!-- Ohne diesen Text verweigert macOS das Steuern von Messages -->
    <key>NSAppleEventsUsageDescription</key>
    <string>HortPRO Watcher verschickt Meldungen über die Nachrichten-App und Mail an die von dir eingetragenen Empfänger.</string>
</dict>
</plist>
PLIST

# --------------------------------------------------------------------------- #
# Signieren
# --------------------------------------------------------------------------- #

if [ "$MODE" = "--release" ]; then
    DEV_ID="${HORTPRO_DEV_ID:-$(security find-identity -v -p codesigning \
        | grep "Developer ID Application" | head -1 \
        | sed 's/.*"\(.*\)"/\1/')}"
    if [ -z "$DEV_ID" ]; then
        echo "Kein 'Developer ID Application'-Zertifikat gefunden." >&2
        echo "Ohne das ist Notarisierung nicht möglich." >&2
        exit 1
    fi

    echo "==> Signiere mit '$DEV_ID'"
    # Hardened Runtime und sicherer Zeitstempel sind Pflicht für die
    # Notarisierung; die Entitlements erlauben das Steuern von Messages.
    codesign --force --options runtime --timestamp \
             --entitlements "$ENTITLEMENTS" \
             --sign "$DEV_ID" "$APP"
    codesign --verify --strict --verbose=2 "$APP"
else
    # Die Signatur bestimmt, als "wer" die App gegenüber Schlüsselbund und
    # Automation-Berechtigung auftritt. Eine Ad-hoc-Signatur ändert sich bei
    # JEDEM Build -> macOS hält die App für eine andere und fragt erneut nach.
    SIGN_IDENTITY="${HORTPRO_SIGN_IDENTITY:-}"
    if [ -z "$SIGN_IDENTITY" ] \
       && security find-identity -v -p codesigning 2>/dev/null \
          | grep -q "HortPRO Watcher Self-Signed"; then
        SIGN_IDENTITY="HortPRO Watcher Self-Signed"
    fi

    if [ -n "$SIGN_IDENTITY" ]; then
        echo "==> Signiere mit '$SIGN_IDENTITY'"
        codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"
    else
        echo "==> Signiere ad-hoc"
        echo "    Hinweis: Ad-hoc-Signaturen wechseln bei jedem Build. Schlüsselbund"
        echo "    und Automation fragen deshalb nach jedem Neubau erneut nach."
        echo "    Abhilfe: selbstsignierte Identität anlegen, siehe README."
        codesign --force --sign - --timestamp=none "$APP" 2>/dev/null
    fi
fi

echo "==> Fertig: $APP"

# --------------------------------------------------------------------------- #
# Notarisieren
# --------------------------------------------------------------------------- #

if [ "$MODE" = "--release" ]; then
    echo "==> Packe für die Einreichung"
    rm -f "$ZIP"
    ditto -c -k --keepParent --sequesterRsrc "$APP" "$ZIP"

    echo "==> Reiche bei Apple ein (Profil: $NOTARY_PROFILE) — das dauert etwas"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait

    echo "==> Hefte das Ticket an"
    xcrun stapler staple "$APP"

    echo "==> Prüfe das Ergebnis"
    xcrun stapler validate "$APP"
    spctl --assess --type execute --verbose=2 "$APP"

    echo "==> Packe die notarisierte Fassung"
    rm -f "$ZIP"
    ditto -c -k --keepParent --sequesterRsrc "$APP" "$ZIP"
    echo "==> Release fertig: $ZIP"
fi

# --------------------------------------------------------------------------- #
# Installieren
# --------------------------------------------------------------------------- #

if [ "$MODE" = "--install" ] || [ "$MODE" = "--release" ]; then
    echo "==> Installiere nach /Applications"
    osascript -e 'quit app "HortPRO Watcher"' 2>/dev/null || true
    sleep 1
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP" "/Applications/"
    open "/Applications/$APP_NAME.app"
    echo "==> Läuft — Symbol erscheint in der Menüleiste"
fi
