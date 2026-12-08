#!/bin/sh
# Screenshots of the iPhone app in the Simulator, light and dark, with invented data (`-demo`).
# Used by .github/workflows/ios.yml; runs on any Mac with Xcode:  sh ios/tools/screenshots.sh <PhysioPulse.app> <out dir>
set -e
APP="$1"; OUT="$2"; mkdir -p "$OUT"
BID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
UDID="$(xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
c=[x for r,l in d.items() if "iOS" in r for x in l if x["name"].startswith("iPhone") and "Pro" in x["name"] and "Max" not in x["name"]]
c=c or [x for r,l in d.items() if "iOS" in r for x in l if x["name"].startswith("iPhone")]
print(c[-1]["udid"])')"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$UDID" "$APP"
shot() { # name, args…
  name="$1"; shift
  for look in light dark; do
    xcrun simctl ui "$UDID" appearance "$look"
    xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
    xcrun simctl launch "$UDID" "$BID" -demo "$@" >/dev/null
    sleep 4
    xcrun simctl io "$UDID" screenshot "$OUT/$name-$look.png" >/dev/null
  done
}
shot 0a-entrar -demoGate signin -demoServer physiopulse-clinica.duckdns.org
shot 0b-criar-conta -demoGate signin -demoStep signup -demoServer physiopulse-clinica.duckdns.org
shot 0c-primeira-vez -demoGate signin -demoServer none
shot 0d-bloqueado -demoGate locked
shot 1-hoje -demoTab today
shot 2-sessao -demoTab today -demoOpen appointment
shot 3-agenda -demoTab schedule
shot 4-utentes -demoTab patients
shot 5-ficha -demoTab patients -demoOpen patient
shot 6-nota -demoTab patients -demoOpen note
shot 7-definicoes -demoTab settings
ls -l "$OUT"
