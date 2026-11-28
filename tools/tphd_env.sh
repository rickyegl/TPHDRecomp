# Twilight Princess HD port: put the MSYS2 CLANG64 toolchain first on PATH.
# usage (Git Bash or MSYS2 shell): . tools/tphd_env.sh
# Override the MSYS2 root with MSYS2_ROOT (e.g. MSYS2_ROOT=/c/msys64) if installed elsewhere.
export MSYSTEM=CLANG64
if [ -n "${MSYS2_ROOT:-}" ] && [ -d "${MSYS2_ROOT}/clang64/bin" ]; then
  export PATH="${MSYS2_ROOT}/clang64/bin:${MSYS2_ROOT}/usr/bin:$PATH"
elif [ -d "/clang64/bin" ]; then
  export PATH="/clang64/bin:/usr/bin:$PATH"
elif [ -d "/c/msys64/clang64/bin" ]; then
  export PATH="/c/msys64/clang64/bin:/c/msys64/usr/bin:$PATH"
fi
