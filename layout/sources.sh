#!/usr/bin/env bash
# Lists the checksums of every file the layout is made from.
#   layout/sources.sh > layout/sources.sha256        after a new layout was copied here
#   layout/sources.sh | diff layout/sources.sha256 - is the layout still up to date?
cd "$(dirname "$0")/.." && LC_ALL=C sha256sum rtl/* src/config.json src/*.tcl ./*.py
