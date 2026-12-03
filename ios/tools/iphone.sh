#!/bin/sh
# PhysioPulse for iPhone — build and install from a Mac with Xcode and a free Apple account.
#
#   sh ios/tools/iphone.sh setup      first time: finds your Apple team, writes Config/Local.xcconfig, opens Xcode
#   sh ios/tools/iphone.sh update     gets the latest version, builds it and installs it on the iPhone
#                                     (also renews the 7 days a free account gives)
#   sh ios/tools/iphone.sh auto-on    the Mac runs "update" by itself every day at 13:00 when it's needed
#   sh ios/tools/iphone.sh auto-off   stops that
#
# Double-clickable versions: ios/Preparar iPhone.command and ios/Atualizar iPhone.command.
# Guide: ios/README.md.
set -e
IOS="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$IOS/.." && pwd)"
LOCAL="$IOS/Config/Local.xcconfig"
BUILD="$IOS/build"
STATE="$IOS/.last-install"
AGENT="$HOME/Library/LaunchAgents/app.physiopulse.iphone-update.plist"
QUIET=0
[ "$2" = "--quiet" ] && QUIET=1

say()  { [ $QUIET = 1 ] || printf '\n▸ %s\n' "$1"; }
fail() { printf '\n✗ %s\n' "$1" >&2; [ $QUIET = 1 ] && notify "$1"; exit 1; }
notify() { osascript -e "display notification \"$1\" with title \"PhysioPulse iPhone\"" >/dev/null 2>&1 || true; }

[ "$(uname)" = "Darwin" ] || fail "Isto só funciona num Mac. / This only works on a Mac."
xcode-select -p >/dev/null 2>&1 && command -v xcodebuild >/dev/null || fail "Instale o Xcode (App Store), abra-o uma vez e aceite a licença. / Install Xcode, open it once and accept the licence."

team_from_keychain() {
  # The team id is the OU of your "Apple Development" certificate (Xcode makes it when you add your Apple ID).
  security find-certificate -a -c "Apple Development" -p 2>/dev/null \
    | awk '/BEGIN CERT/{c=""} {c=c $0 "\n"} /END CERT/{print c > "/dev/stdout"; exit}' \
    | openssl x509 -noout -subject 2>/dev/null \
    | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1
}

current_team() { [ -f "$LOCAL" ] && sed -n 's/^DEVELOPMENT_TEAM *= *//p' "$LOCAL" | head -1; }

setup() {
  T="${TEAM:-$(team_from_keychain)}"
  if [ -z "$T" ]; then
    cat <<EOF

Falta o certificado da sua conta Apple neste Mac.
  1. Abra o Xcode › Settings (⌘,) › Accounts › + › Apple ID, e entre com a sua conta.
  2. Escolha a equipa "(Personal Team)" › Manage Certificates… › + › Apple Development.
  3. Corra isto outra vez.

Your Apple account's certificate isn't on this Mac yet: Xcode › Settings › Accounts › add your Apple ID,
then Manage Certificates… › + › Apple Development, and run this again.
EOF
    exit 1
  fi
  ID="app.physiopulse.iphone.$(echo "$T" | tr 'A-Z' 'a-z')"
  cat > "$LOCAL" <<EOF
// Made by ios/tools/iphone.sh setup on $(date +%Y-%m-%d). Only on this Mac (not in git).
DEVELOPMENT_TEAM = $T
// A free Apple account needs a bundle id nobody else uses: this one ends with your team id.
PRODUCT_BUNDLE_IDENTIFIER = $ID
EOF
  say "Equipa $T, identificador $ID (Config/Local.xcconfig)"
  open "$IOS/PhysioPulse.xcodeproj"
  cat <<EOF

No Xcode:
  1. Ligue o iPhone com o cabo e escolha-o lá em cima (ao lado de "PhysioPulse").
  2. Carregue em ▶ (⌘R).
  3. No iPhone, da primeira vez: Definições › Geral › VPN e gestão de dispositivos › a sua conta › Confiar.
     Se pedir, ligue o Modo de programador (Definições › Privacidade e segurança) e reinicie o iPhone.
  4. Para atualizar no futuro: duplo clique em "Atualizar iPhone" nesta pasta.

In Xcode: plug in the iPhone, pick it at the top, press ▶. First time on the iPhone: Settings › General ›
VPN & Device Management › trust your account; turn on Developer Mode if asked. To update later,
double-click "Atualizar iPhone" in this folder.
EOF
}

# The iPhone to install on: "<devicectl id> <hardware udid>" of the first paired iPhone (cable or Wi-Fi).
find_iphone() {
  J="$(mktemp)"
  xcrun devicectl list devices --json-output "$J" >/dev/null 2>&1 || { rm -f "$J"; return 1; }
  /usr/bin/python3 - "$J" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))["result"]["devices"]
def ok(x):
    h, c = x.get("hardwareProperties", {}), x.get("connectionProperties", {})
    return h.get("platform") == "iOS" and h.get("deviceType") == "iPhone" and c.get("pairingState") == "paired"
phones = [x for x in d if ok(x)]
phones.sort(key=lambda x: x.get("connectionProperties", {}).get("transportType") != "wired")
if phones:
    p = phones[0]
    print(p["identifier"], p["hardwareProperties"].get("udid", ""), p.get("deviceProperties", {}).get("name", "iPhone").replace(" ", "_"))
PY
  rm -f "$J"
}

version_in_repo() { sed -n 's/^MARKETING_VERSION *= *//p' "$IOS/Config/Base.xcconfig" | head -1; }

update() {
  [ -f "$LOCAL" ] || setup_first="yes"
  [ -n "$setup_first" ] && { [ $QUIET = 1 ] && exit 0; say "Primeiro, a configuração (só uma vez)"; setup; exit 0; }

  if [ -d "$REPO/.git" ]; then
    say "A buscar a versão mais recente (git pull)"
    git -C "$REPO" pull --ff-only --quiet origin main || fail "Não foi possível atualizar a pasta (git pull). Há alterações locais? / Couldn't update the folder."
  fi
  V="$(version_in_repo)"

  if [ $QUIET = 1 ] && [ -f "$STATE" ]; then
    # Automatic run: only when there's a new version, or the 7 days are nearly over (5 days since the last install).
    LASTV="$(sed -n 2p "$STATE")"; LAST="$(sed -n 1p "$STATE")"
    AGE=$(( ( $(date +%s) - ${LAST:-0} ) / 86400 ))
    [ "$LASTV" = "$V" ] && [ "$AGE" -lt 5 ] && exit 0
  fi

  say "À procura do iPhone"
  set -- $(find_iphone || true)
  DEV="$1"; UDID="$2"; NAME="$(echo "${3:-iPhone}" | tr '_' ' ')"
  if [ -z "$DEV" ]; then
    [ $QUIET = 1 ] && exit 0
    fail "Não encontrei o iPhone. Ligue-o com o cabo, desbloqueie-o e confie neste Mac. / No iPhone found: plug it in, unlock it and trust this Mac."
  fi

  say "A compilar a versão $V para $NAME (1–3 minutos)"
  DEST="generic/platform=iOS"; [ -n "$UDID" ] && DEST="platform=iOS,id=$UDID"
  LOG="$BUILD/build.log"; mkdir -p "$BUILD"
  if ! xcodebuild -project "$IOS/PhysioPulse.xcodeproj" -scheme PhysioPulse -configuration Release \
        -destination "$DEST" -derivedDataPath "$BUILD/dd" \
        -allowProvisioningUpdates -allowProvisioningDeviceRegistration build >"$LOG" 2>&1; then
    grep -E "error:|Signing" "$LOG" | tail -8 >&2 || true
    fail "A compilação falhou (detalhes em ios/build/build.log). Abra o Xcode e carregue em ▶ uma vez. / The build failed; see ios/build/build.log."
  fi
  APP="$BUILD/dd/Build/Products/Release-iphoneos/PhysioPulse.app"

  say "A instalar no $NAME"
  xcrun devicectl device install app --device "$DEV" "$APP" >/dev/null || fail "Não foi possível instalar. Desbloqueie o iPhone e tente de novo. / Couldn't install: unlock the iPhone and try again."
  printf '%s\n%s\n' "$(date +%s)" "$V" > "$STATE"
  BID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist" 2>/dev/null || true)"
  [ -n "$BID" ] && xcrun devicectl device process launch --device "$DEV" "$BID" >/dev/null 2>&1 || true
  say "Pronto: PhysioPulse $V no $NAME, abre durante mais 7 dias. / Done."
  [ $QUIET = 1 ] && notify "PhysioPulse $V instalado no $NAME."
  return 0
}

auto_on() {
  mkdir -p "$(dirname "$AGENT")"
  cat > "$AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>app.physiopulse.iphone-update</string>
  <key>ProgramArguments</key><array><string>/bin/sh</string><string>$IOS/tools/iphone.sh</string><string>update</string><string>--quiet</string></array>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>13</integer><key>Minute</key><integer>0</integer></dict>
  <key>StandardOutPath</key><string>$BUILD/auto.log</string>
  <key>StandardErrorPath</key><string>$BUILD/auto.log</string>
</dict></plist>
EOF
  mkdir -p "$BUILD"
  launchctl unload "$AGENT" 2>/dev/null || true
  launchctl load "$AGENT"
  say "Ligado: todos os dias às 13:00, se o iPhone estiver por perto e for preciso, o Mac instala a versão nova e renova os 7 dias."
}

auto_off() {
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"
  say "Desligado."
}

case "$1" in
  setup) setup ;;
  update) update ;;
  auto-on) auto_on ;;
  auto-off) auto_off ;;
  *) echo "Use: sh ios/tools/iphone.sh setup | update | auto-on | auto-off"; exit 1 ;;
esac
