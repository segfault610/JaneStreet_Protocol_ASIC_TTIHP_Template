#!/usr/bin/env bash
# Load the image on the board without a reboot:  fpga/load.sh <build folder>
# The board's own start-up image is not changed; a reboot brings it back.
set -euo pipefail
B=${1:?usage: fpga/load.sh <build folder>}
BOARD=${BOARD:-root@chameleon96.local}
HERE=$(cd "$(dirname "$0")" && pwd)
tar czf - -C "$B" polyglot.rbf polyglot.dtbo -C "$HERE/host" pgbridge.c | ssh -o LogLevel=ERROR "$BOARD" '
    set -e
    cd /root && tar xzf - && gcc -O2 -Wall -o pgbridge pgbridge.c
    cp polyglot.rbf polyglot.dtbo /lib/firmware/
    O=/sys/kernel/config/device-tree/overlays/polyglot
    [ ! -d $O ] || rmdir $O
    mkdir $O && echo polyglot.dtbo > $O/path
    echo "overlay: $(cat $O/status), FPGA: $(cat /sys/class/fpga_manager/fpga0/state)"'
