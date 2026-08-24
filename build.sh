#!/bin/bash
# Baut HortProWatch zu einem fertigen .app-Bundle.
#
#   ./build.sh            bauen nach dist/
#   ./build.sh --install  zusätzlich nach /Applications kopieren und starten
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="HortPRO Watcher"
BUNDLE_ID="de.hortpro.watch"
VERSION="1.0"
DIST="dist"
APP="$DIST/$APP_NAME.app"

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
    <string>HortPRO Watcher verschickt Meldungen über die Nachrichten-App an die von dir eingetragenen Rufnummern.</string>
</dict>
</plist>
PLIST

# Die Signatur bestimmt, als "wer" die App gegenüber Schlüsselbund und
# Automation-Berechtigung auftritt. Eine Ad-hoc-Signatur ändert sich bei
# JEDEM Build -> macOS hält die App für eine andere und fragt erneut nach.
# Eine selbstsignierte Identität bleibt stabil. Anlegen: siehe README.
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

echo "==> Fertig: $APP"

if [ "${1:-}" = "--install" ]; then
    echo "==> Installiere nach /Applications"
    osascript -e 'quit app "HortPRO Watcher"' 2>/dev/null || true
    sleep 1
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP" "/Applications/"
    open "/Applications/$APP_NAME.app"
    echo "==> Läuft — Symbol erscheint in der Menüleiste"
fi
