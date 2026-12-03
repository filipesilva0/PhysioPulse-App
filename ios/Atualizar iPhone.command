#!/bin/sh
# Double-click on the Mac: install the latest PhysioPulse on the iPhone and renew its 7 days (see README.md).
cd "$(dirname "$0")" && sh tools/iphone.sh update
echo; echo "Pode fechar esta janela. / You can close this window."
