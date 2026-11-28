#!/usr/bin/env bash
# Run the Windows build for a while from run/: tools/tphd_run.sh SECONDS LOG [NAME=value ...]
# (MSYS2's timeout drops the variables of its own environment for a native program: they are passed
# through env after it.)
set -e
here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/tools/tphd_env.sh"
secs="$1"; log="$2"; shift 2
mkdir -p "$here/run"
cd "$here/run"
timeout "$secs" env "$@" ../build/win/tphd.exe --game ../game --save ./save > "$log" 2>&1 || true
