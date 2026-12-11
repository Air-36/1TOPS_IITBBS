#!/usr/bin/env bash
# =============================================================================
# setup.sh - one-time setup of a host PC that loads the Raspberry Pi 4 SPI-slave boot server
#
#   git clone <repo> && cd <repo>/software/rpi4_spi_slave/host && ./setup.sh
#
# What it does (safe to run again):
#   1. checks python3 (>= 3.6)
#   2. makes a private Python environment here (.venv) with pyserial + pyelftools
#      (falls back to the system python3 if venv is not available and pyserial is installed)
#   3. checks that you may open serial ports (Linux: group 'dialout' or 'uucp'), and offers
#      to add you (needs sudo; takes effect after you log out and in again)
#   4. warns if ModemManager is running (it can grab USB serial ports on Ubuntu)
#   5. lists the serial ports and, if the Pi is connected and running, checks that it answers
# Nothing is installed system-wide unless you agree to the group change.
# The Pi's SD card must already hold the SPI-slave firmware (software/rpi4_spi_slave/README.md).
# =============================================================================
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
ok()   { printf '  [ok]   %s\n' "$*"; }
warn() { printf '  [warn] %s\n' "$*"; }
fail() { printf '  [FAIL] %s\n' "$*"; exit 1; }

echo "== 1. python3"
command -v python3 >/dev/null 2>&1 || fail "python3 not found (Ubuntu/Debian: sudo apt install python3 python3-venv)"
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 6) else 1)' \
  || fail "python3 >= 3.6 needed (found $(python3 --version 2>&1))"
ok "$(python3 --version 2>&1)"

echo "== 2. Python packages (pyserial, pyelftools)"
PY=""
if [ -x .venv/bin/python3 ] || python3 -m venv .venv >/dev/null 2>&1; then
  if .venv/bin/python3 -m pip install -q --upgrade pip >/dev/null 2>&1 && \
     .venv/bin/python3 -m pip install -q -r requirements.txt; then
    PY="$HERE/.venv/bin/python3"; ok "installed into $HERE/.venv"
  else
    warn "pip could not install into .venv (offline?)"
  fi
else
  warn "python3 -m venv failed (Ubuntu/Debian: sudo apt install python3-venv)"
fi
if [ -z "$PY" ]; then
  if python3 -c 'import serial' 2>/dev/null; then
    PY="$(command -v python3)"; ok "using the system python3 (pyserial already installed)"
    python3 -c 'import elftools' 2>/dev/null || warn "pyelftools missing: only prebuilt images/*.bin can be loaded"
  else
    fail "no pyserial: connect to the internet and run ./setup.sh again, or install it
         (sudo apt install python3-serial python3-pyelftools   or   python3 -m pip install --user pyserial pyelftools)"
  fi
fi

echo "== 3. serial port permission"
case "$(uname -s)" in
  Linux)
    grp=""
    for g in dialout uucp; do getent group "$g" >/dev/null 2>&1 && { grp="$g"; break; }; done
    if [ -z "$grp" ]; then
      warn "no 'dialout'/'uucp' group on this system; if opening the port fails, check the tty's group (ls -l /dev/ttyUSB*)"
    elif id -nG "$USER" | tr ' ' '\n' | grep -qx "$grp"; then
      ok "$USER is in group '$grp'"
    else
      warn "$USER is not in group '$grp': opening /dev/ttyUSB* will fail with 'Permission denied'"
      if [ -t 0 ]; then
        read -r -p "         add $USER to '$grp' now (sudo usermod -aG $grp $USER)? [y/N] " ans
        if [ "${ans:-n}" = y ] || [ "${ans:-n}" = Y ]; then
          sudo usermod -aG "$grp" "$USER" && warn "done: log out and log in again, then run ./setup.sh once more"
        fi
      fi
    fi
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet ModemManager 2>/dev/null; then
      warn "ModemManager is running: it may probe the adapter at plug-in and swallow bytes for a few seconds."
      warn "If loading fails right after plugging in, wait 10 s, or: sudo systemctl stop ModemManager"
    fi ;;
  Darwin) ok "macOS: no group needed (ports are /dev/cu.usbserial-*)" ;;
  *)      ok "$(uname -s): no permission check" ;;
esac

echo "== 4. serial ports"
"$PY" spi_host.py ports || true

echo "== 5. Pi SPI slave"
if "$PY" spi_host.py check; then
  ok "ready. Load a program with:  ./spi_host load images/<name>_mode0.bin"
else
  warn "the Pi did not answer (not connected or not powered yet). When it is, run:  ./spi_host check"
fi
echo
echo "Usage:  ./spi_host check | ports | stat | time | load IMAGE [--mode 0|1] [--port PORT]   (README.md)"
