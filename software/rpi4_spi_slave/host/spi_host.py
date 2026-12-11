#!/usr/bin/env python3
"""spi_host.py - host PC tool for the Raspberry Pi 4 SPI-slave boot server.

The Pi 4 (bare-metal program from software/rpi4_spi_slave, already on its SD card) serves
the SPI boot stream to the 1TOPS SoC. This tool runs on the PC that is connected to the Pi
through a 3.3 V USB-UART adapter (Pi header pin 8 GPIO14 TXD, pin 10 GPIO15 RXD, GND).

  spi_host.py ports                     list serial ports; mark the FPGA boards' own bridges
  spi_host.py check                     find the Pi, check that it answers (STAT)
  spi_host.py load IMAGE [options]      send a boot stream; the Pi then serves it on the next
                                        SoC reset (ZCU102 SW20 / Basys 3 btnC)
  spi_host.py stat                      ARMED=<len> SENT=<bytes served> REM=<left>
  spi_host.py time [--sclk-khz 500]     Pi loop timing, margin judged for the real SPI clock

IMAGE is either
  - a prebuilt boot stream (.bin, starts with "BOOT"), e.g. images/factorial_mode0.bin, or
  - a program ELF (.elf): the stream is built here (needs pyelftools), mode 0 = [program],
    mode 1 = [external boot ROM][program] (--mode 1, --ext defaults to software/build/bootrom_ext.elf).

Port selection: --port PORT, else the port remembered from the last successful run, else the
only USB serial port that is not an FPGA board bridge (ZCU102 CP2108, Basys 3 FT2232); if
there are several, each is asked "STAT" and the one that answers like the Pi is used.

Protocol (software/rpi4_spi_slave/src/protocol.h): "PICO" + u32 length (LE) + stream -> "OK";
"E2" = bad length, "E3" = timeout. "STAT" / "TIME" -> one text line. Only talk to the Pi while
the SoC is NOT booting: the Pi reads its UART only while CS is high.
Needs pyserial (pip install pyserial); ELF input also needs pyelftools.
"""
import argparse
import json
import os
import struct
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SOFTWARE = os.path.abspath(os.path.join(HERE, "..", ".."))
CONFIG = os.path.join(HERE, ".spi_host.json")          # remembered adapter (git-ignored)
BAUD = 115200
MAX_STREAM = 96 * 1024                                 # main.c MAX_STREAM
MAGIC = b"BOOT"

# USB-UART bridges that belong to FPGA boards, never the Pi adapter
BOARD_BRIDGES = {
    (0x10C4, 0xEA71): "ZCU102 on-board CP2108 (J83: debugger UART on channel 2)",
    (0x0403, 0x6010): "FT2232 (Basys 3 on-board USB-UART / JTAG)",
}


def die(msg, code=1):
    sys.stderr.write("ERROR: " + msg + "\n")
    sys.exit(code)


def need_serial():
    try:
        import serial                                   # noqa: F401
        import serial.tools.list_ports                  # noqa: F401
    except ImportError:
        die("pyserial is missing: run ./setup.sh (or: python3 -m pip install pyserial)")


# ---------------------------------------------------------------------------
# ports
# ---------------------------------------------------------------------------
def list_ports():
    import serial.tools.list_ports
    return sorted(serial.tools.list_ports.comports(), key=lambda p: p.device)


def is_board(p):
    return (p.vid, p.pid) in BOARD_BRIDGES


def port_id(p):
    return {"vid": p.vid, "pid": p.pid, "serial": p.serial_number, "location": p.location}


def load_cfg():
    try:
        with open(CONFIG) as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return {}


def save_cfg(p):
    try:
        with open(CONFIG, "w") as fh:
            json.dump({"device": p.device, **port_id(p)}, fh, indent=1)
    except OSError:
        pass


def ask_stat(dev, timeout=1.5):
    """Send STAT; return the reply line, or None."""
    import serial
    try:
        with serial.Serial(dev, BAUD, timeout=0.2) as s:
            s.reset_input_buffer()
            s.write(b"STAT")
            s.flush()
            reply, t_end = b"", time.time() + timeout
            while time.time() < t_end and not reply.endswith(b"\n"):
                reply += s.read(256)
    except Exception as e:                              # busy, no permission, unplugged
        return "ERR " + str(e)
    line = reply.decode(errors="replace").strip().splitlines()
    return line[-1] if line else None


def parse_stat(line):
    try:
        return {k: int(v) for k, v in (x.split("=") for x in line.split())}
    except (ValueError, AttributeError):
        return None


def find_port(explicit=None, quiet=False):
    """Return the device name of the Pi's USB-UART adapter."""
    ports = list_ports()
    if explicit:
        return explicit
    cfg = load_cfg()
    if cfg:
        for p in ports:                                 # same adapter, maybe a new tty name
            if cfg.get("vid") == p.vid and cfg.get("pid") == p.pid and \
                    cfg.get("serial") == p.serial_number and (p.serial_number or cfg.get("device") == p.device):
                return p.device
    cand = [p for p in ports if p.vid is not None and not is_board(p)]
    if not cand:
        die("no USB serial adapter found (board bridges excluded). Check the Pi's USB-UART adapter, "
            "or give --port. 'spi_host.py ports' lists what is connected.")
    if len(cand) == 1:
        return cand[0].device
    if not quiet:
        print("several USB serial adapters: asking each one for the Pi's STAT reply ...")
    hits = []
    for p in cand:
        r = ask_stat(p.device)
        if r and parse_stat(r) and "ARMED" in r:
            hits.append(p)
    if len(hits) == 1:
        save_cfg(hits[0])
        return hits[0].device
    die("could not pick the Pi's adapter automatically (%s). Give --port; 'spi_host.py ports' lists them."
        % ("none answered" if not hits else "several answered"))


# ---------------------------------------------------------------------------
# images
# ---------------------------------------------------------------------------
def load_image(path, mode, ext):
    if not os.path.isfile(path):
        die("image not found: %s" % path)
    if path.lower().endswith(".elf"):
        sys.path.insert(0, SOFTWARE)
        try:
            import make_image                           # software/make_image.py (needs pyelftools)
        except ImportError as e:
            die("building a stream from an ELF needs pyelftools (%s): run ./setup.sh, or use a "
                "prebuilt images/*.bin" % e)
        test, tchunks, _ = make_image.build_image(path, dump=True)
        if mode == 0:
            return test
        ext = ext or os.path.join(SOFTWARE, "build", "bootrom_ext.elf")
        if not os.path.isfile(ext):
            die("mode 1 needs the external boot ROM ELF (%s); build it on the server "
                "(make -C software build/bootrom_ext.elf) or give --ext" % ext)
        e, echunks, eentry = make_image.build_image(ext, dump=True)
        if eentry < make_image.EXT_BASE:
            die("external boot ROM entry below EXT_BASE")
        for addr, size, _ in tchunks:
            if addr < make_image.EXT_BASE + 0x400 and addr + size > make_image.EXT_BASE:
                die("program overlaps the external boot ROM region (mode 1)")
        return e + test
    with open(path, "rb") as fh:
        data = fh.read()
    if not data.startswith(MAGIC):
        die("%s does not start with %r: not a boot stream (make_image.py output)" % (path, MAGIC))
    return data


# ---------------------------------------------------------------------------
# commands
# ---------------------------------------------------------------------------
def cmd_ports(a):
    need_serial()
    ports = list_ports()
    if not ports:
        print("no serial ports")
        return
    cfg = load_cfg()
    for p in ports:
        vidpid = "%04x:%04x" % (p.vid, p.pid) if p.vid is not None else "    -    "
        note = BOARD_BRIDGES.get((p.vid, p.pid), "")
        if cfg and cfg.get("device") == p.device:
            note = (note + "  " if note else "") + "<- remembered Pi adapter"
        print("%-22s %s  %-40s %s" % (p.device, vidpid, (p.description or "")[:40], note))


def cmd_check(a):
    need_serial()
    dev = find_port(a.port)
    r = ask_stat(dev)
    if not r or r.startswith("ERR"):
        hint = ""
        if r and ("ermission" in r or "denied" in r):
            if os.name == "nt":
                hint = (" (Windows: the COM port is in use: close HTerm / PuTTY / Arduino IDE or any "
                        "other program that has it open)")
            else:
                hint = " (no permission: add yourself to the 'dialout' group and log in again; see README)"
        die("no answer from the Pi on %s: %s%s. Check: Pi powered and booted (banner "
            "'RPI4-SPI-SLAVE ready'), adapter TX->Pi pin 10, RX<-Pi pin 8, GND, 115200 baud."
            % (dev, r or "silence", hint))
    st = parse_stat(r)
    print("Pi SPI slave on %s: %s" % (dev, r))
    if st and st.get("ARMED", 0) and st.get("REM", 0) == 0:
        print("  (the last stream was served completely; load a new one before the next boot)")
    for p in list_ports():
        if p.device == dev:
            save_cfg(p)


def cmd_load(a):
    need_serial()
    import serial
    stream = load_image(a.image, a.mode, a.ext)
    if len(stream) > MAX_STREAM:
        die("stream is %d bytes, the Pi holds at most %d" % (len(stream), MAX_STREAM))
    dev = find_port(a.port)
    pre = ask_stat(dev)
    if not pre or pre.startswith("ERR") or not parse_stat(pre):
        die("the Pi does not answer on %s (%s): run 'spi_host.py check'" % (dev, pre or "silence"))
    payload = b"PICO" + struct.pack("<I", len(stream)) + stream
    secs = len(payload) * 10.0 / BAUD
    print("sending %d-byte stream to the Pi on %s (%.1f s at %d baud) ..." % (len(stream), dev, secs, BAUD))
    with serial.Serial(dev, BAUD, timeout=3) as s:
        s.reset_input_buffer()
        s.write(payload)
        s.flush()                                        # returns when everything is transmitted
        reply = s.read(2)
    if reply != b"OK":
        die("the Pi answered %r (expected b'OK'; E2 = bad length, E3 = timeout while receiving)" % reply)
    post = parse_stat(ask_stat(dev) or "")
    if not post or post.get("ARMED") != len(stream) or post.get("SENT") != 0:
        die("the Pi acknowledged but STAT does not show the new stream armed: %r" % post)
    for p in list_ports():
        if p.device == dev:
            save_cfg(p)
    print("OK: the Pi is armed with %d bytes (ACT LED on)." % len(stream))
    print("Now reset the SoC: ZCU102 SW20 / Basys 3 btnC. The boot ROM pulls the stream; the Pi's ACT LED")
    print("goes off when everything has been sent. Afterwards 'spi_host.py stat' shows REM=0.")
    print("Load again before every boot: a SoC reset does not rewind the Pi.")


def cmd_stat(a):
    need_serial()
    dev = find_port(a.port)
    r = ask_stat(dev)
    if not r or r.startswith("ERR"):
        die("no answer on %s: %s" % (dev, r or "silence"))
    print(r)


def cmd_time(a):
    need_serial()
    import serial
    dev = find_port(a.port)
    with serial.Serial(dev, BAUD, timeout=0.2) as s:
        s.reset_input_buffer()
        s.write(b"TIME")
        s.flush()
        reply, t_end = b"", time.time() + 3.0
        while time.time() < t_end and not reply.endswith(b"\n"):
            reply += s.read(256)
    line = reply.decode(errors="replace").strip()
    if not line:
        die("no answer on %s" % dev)
    print(line)
    try:
        worst = int(line.split("worst_reaction_ns=")[1].split()[0])
    except (IndexError, ValueError):
        return
    half_ns = 1e6 / (2.0 * a.sclk_khz)
    ok = worst * 2 <= half_ns
    print("for SCLK %g kHz (half period %.0f ns): margin %s (worst reaction %d ns, needs <= %.0f ns)"
          % (a.sclk_khz, half_ns, "OK" if ok else "LOW", worst, half_ns / 2))
    if not ok:
        print("  -> slow the SoC SPI clock: software/common/loader.S SCKDIV_VAL, make rom, rebuild the FPGA")


def main():
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--port", help="serial port of the Pi's USB-UART adapter (default: automatic)")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd")
    sub.add_parser("ports", help="list serial ports", parents=[common])
    sub.add_parser("check", help="find the Pi and check that it answers", parents=[common])
    p = sub.add_parser("load", help="send a boot stream (.bin) or build one from an ELF and send it",
                       parents=[common])
    p.add_argument("image")
    p.add_argument("--mode", type=int, choices=[0, 1], default=0, help="ELF input only: 0 = [program], "
                   "1 = [external boot ROM][program] (default 0)")
    p.add_argument("--ext", help="ELF input, mode 1: external boot ROM ELF (default software/build/bootrom_ext.elf)")
    sub.add_parser("stat", help="bytes armed / served", parents=[common])
    p = sub.add_parser("time", help="Pi loop timing and SPI margin", parents=[common])
    p.add_argument("--sclk-khz", type=float, default=500.0,
                   help="SoC SPI clock (default 500: 100 MHz SoC, SCKDIV 99)")
    a = ap.parse_args()
    if not a.cmd:
        ap.print_help()
        return 1
    {"ports": cmd_ports, "check": cmd_check, "load": cmd_load, "stat": cmd_stat, "time": cmd_time}[a.cmd](a)
    return 0


if __name__ == "__main__":
    sys.exit(main())
