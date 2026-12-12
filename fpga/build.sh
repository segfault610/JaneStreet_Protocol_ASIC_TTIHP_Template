#!/usr/bin/env bash
# Build the FPGA image for the Chameleon96 (Cyclone V 5CSEBA6U19I7), 10-15 minutes.
#   TEMPLATE=<base project> BUILD=<folder outside git> fpga/build.sh
# TEMPLATE is a working Chameleon96 project (files led_blink_linux.*, QSYS/, hps_isw_handoff/). It holds
# the DDR3 and pin settings of the board and comes from Intel's tools, so it is not part of this repository.
# Result: $BUILD/polyglot.rbf and polyglot.dtbo. Stops if the timing is not met.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
: "${TEMPLATE:?set TEMPLATE to a working Chameleon96 base project}"
: "${BUILD:?set BUILD to a folder outside this repository}"
Q=${QUARTUS_ROOTDIR:-$HOME/intelFPGA_lite/20.1/quartus}
export PATH=$Q/sopc_builder/bin:$Q/bin:$PATH
export GLIBC_TUNABLES=glibc.rtld.execstack=2          # Platform Designer (Java) needs this on a new glibc

mkdir -p "$BUILD/QSYS/polyglot" "$BUILD/rtl" && cd "$BUILD"
cp "$TEMPLATE"/led_blink_linux.{qpf,qsf,v} .
cp -r "$TEMPLATE"/hps_isw_handoff .
cp -r "$TEMPLATE"/QSYS/CV96_QSYS.qsys "$TEMPLATE"/QSYS/intr_capturer QSYS/
printf '\n%s\n' 'set_global_assignment -name VERILOG_MACRO "PG_GENERIC_SRAM=1"' >> led_blink_linux.qsf
cp "$REPO"/rtl/*.sv "$REPO"/fpga/rtl/polyglot_harness.* rtl/
cp "$REPO"/fpga/qsys/polyglot_harness_hw.tcl QSYS/polyglot/
SEARCH="$PWD/QSYS/polyglot/*,\$"
(cd QSYS && qsys-script --script="$REPO/fpga/qsys/add_polyglot.tcl" --search-path="$SEARCH")
qsys-generate QSYS/CV96_QSYS.qsys --synthesis=VERILOG --output-directory=QSYS/CV96_QSYS --family="Cyclone V" \
    --part=5CSEBA6U19I7 --search-path="$SEARCH" > qsys_gen.log 2>&1 || { grep -m20 Error qsys_gen.log; exit 1; }
quartus_sh --flow compile led_blink_linux > build.log 2>&1 || { grep -m20 "^Error" build.log; exit 1; }
quartus_cpf -c -o bitstream_compression=on output_files/led_blink_linux.sof polyglot.rbf >> build.log 2>&1
dtc -@ -I dts -O dtb -o polyglot.dtbo "$REPO/fpga/host/polyglot.dts"

echo "--- timing (every slack must be positive)"
grep -A1 "^Type" output_files/led_blink_linux.sta.summary | grep -E "Type|Slack" | paste - -
if grep -qE "^Slack : -" output_files/led_blink_linux.sta.summary; then echo "TIMING NOT MET, do not load this image"; exit 1; fi
echo "--- size"
grep -E "ALMs|registers|RAM Blocks" output_files/led_blink_linux.fit.summary
md5sum polyglot.rbf
