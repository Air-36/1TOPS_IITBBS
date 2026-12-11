# Host PC for the Raspberry Pi 4 SPI-slave boot server

The SoC boots from SPI: after every reset its boot ROM reads a boot stream from the SPI partner, a Raspberry Pi 4
running the bare-metal program in `software/rpi4_spi_slave`. This folder is everything the **host PC** needs to
give the Pi a stream to serve. The host PC is any Linux/macOS PC (Windows: see the end) connected to the Pi through a
3.3 V USB-UART adapter.

```
 host PC ──USB── USB-UART adapter ──UART 115200──▶ Pi 4 (SD card: SPI-slave firmware) ──SPI──▶ FPGA (ZCU102 / Basys 3)
   ./spi_host load images/xxx.bin                      stores the stream, ACT LED on          reset → boot ROM pulls it
```

## 1. Wiring (once)

| From | To | Notes |
|---|---|---|
| USB-UART adapter **TXD** | Pi header **pin 10** (GPIO 15, RXD) | 3.3 V adapter only, never 5 V |
| USB-UART adapter **RXD** | Pi header **pin 8** (GPIO 14, TXD) | |
| USB-UART adapter **GND** | Pi header **pin 6** (or any GND) | |
| Pi header 18 / 15 / 16 / 22 + GND | FPGA SPI header | ZCU102: `fpga/zcu102/README.md` §1a (J55); Basys 3: PMOD JC |

The Pi is powered from its own USB-C supply. Do not connect the adapter's 3.3 V / 5 V pin to the Pi.

## 2. Set up the host PC (once per PC)

```bash
git clone <repository URL>
cd <repository>/software/rpi4_spi_slave/host
./setup.sh
```

`setup.sh` (safe to run again):
- checks `python3`;
- installs `pyserial` and `pyelftools` into a private environment in this folder (`.venv`, nothing system-wide);
- checks that you may open serial ports, and offers to add you to the `dialout` group (then log out and in);
- warns about ModemManager;
- lists the serial ports, and checks the Pi if it is already connected and running.

Without internet, install the two packages from your distribution instead (`sudo apt install python3-serial
python3-pyelftools`) and run `./setup.sh` again.

## 3. Every session

1. Power the Pi (its SD card already holds the firmware). It prints `RPI4-SPI-SLAVE ready` on its UART.
2. Check the link:
   ```bash
   ./spi_host check          # -> Pi SPI slave on /dev/ttyUSB0: ARMED=0 SENT=0 REM=0
   ```
   The adapter is found automatically and remembered (`.spi_host.json`).
   - **Excluded:** the FPGA boards' own USB serial ports (ZCU102 CP2108, Basys 3 FT2232).
   - **If there are several adapters:** each one is asked for the Pi's `STAT` reply, and the one that answers is used.
   - **To choose the port yourself:** add `--port /dev/ttyUSB1`.
3. Optional, once per Pi: check its SPI timing margin for the SoC's SPI clock (500 kHz with the 100 MHz SoC):
   ```bash
   ./spi_host time           # ... margin OK / LOW for SCLK 500 kHz
   ```
   If it says LOW, the SoC's SPI clock must be slowed: `software/common/loader.S` `SCKDIV_VAL`, then `make rom` and
   rebuild the FPGA.

## 4. Boot a program

```bash
./spi_host load images/step_test_mode0.bin     # -> OK: the Pi is armed with N bytes (ACT LED on)
```
Then press the SoC reset: ZCU102 **SW20**, Basys 3 **btnC**. The boot ROM pulls the stream, copies it to the RAMs and
jumps to the program. The Pi's ACT LED goes off when everything has been sent. Afterwards:
```bash
./spi_host stat                                # -> ARMED=N SENT=N REM=0   (all of it was served)
```
**Load again before every boot:** a SoC reset does not rewind the Pi.

Only talk to the Pi (`check`, `stat`, `load`, `time`) while the SoC is not booting. The Pi reads its UART only between
boots.

### Prebuilt images (`images/`)

| Image | Program | Check after boot (debugger: `A <addr>` then `R`) |
|---|---|---|
| `step_test_mode0.bin` | writes markers to DMEM | `0x8001_0000` = `0x11111111`, `+4` = `0x22222222`, `+8` = `0x33333333`, `+0x10` = `0xCAFEBABE` |
| `trap_test_mode0.bin` | boot signature, then software-interrupt trap test | `0x8001_0000` = `0xAA` |
| `factorial_mode0.bin` | `n!` with `n` from `0x8001_0000` | write `n` there with the debugger before the reset (`A 80010000`, `W 5`); result at `0x8001_0004` (`5! = 0x78`) |
| `spi_test_mode0.bin` | SPI FIFO / back-pressure test | see `software/spi_test.S` |
| `*_mode1.bin` | the same, with the external boot ROM stage first ([ext boot ROM][program]) | as above |

On a boot error, the boot ROM writes an error code to `0x8001_7FFC`:
- `0xE1`: bad magic (no stream, or the Pi was not armed);
- `0xE2`: an address outside the RAMs.

The images are built on the server (RISC-V toolchain) and committed:
```bash
make -C software host_images      # -> software/rpi4_spi_slave/host/images/*.bin + SHA256SUMS
```

### Your own program

- **Prebuilt stream:** `./spi_host load my_stream.bin` takes any stream made by `software/make_image.py`, i.e.
  starting with `BOOT`.
- **ELF:** `./spi_host load my_prog.elf [--mode 1]` builds the stream here (`pyelftools`). The program must be linked
  for IMEM `0x8000_0000` / DMEM `0x8001_0000` (`software/link.ld`).
- **Mode 1 from an ELF:** also needs `software/build/bootrom_ext.elf`, which is not in git; build it on the server or
  give `--ext`.

## 5. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `Permission denied` on `/dev/ttyUSB*` | add yourself to `dialout` (`./setup.sh` offers it), then log out and in |
| `check`: no answer | Pi not powered or not booted (SD card needs `bcm2711-rpi-4-b.dtb`, see the Pi README); TX/RX swapped; adapter not 115200 |
| `could not pick the Pi's adapter automatically` | several adapters: `./spi_host ports`, then `--port <device>` |
| `load`: `E3` | bytes lost on the way (USB hub / ModemManager probing right after plug-in): wait 10 s and load again |
| `load`: `E2` | stream larger than the Pi's 96 KB buffer |
| SoC boot error `0xE1` at `0x8001_7FFC` | the Pi was not armed (load before every reset), or SPI wiring / GND |
| `stat` after the boot shows `SENT=0` | CS / SCLK not reaching the Pi: wiring to the FPGA SPI header |

## Windows

Everything works on Windows. `spi_host.py` is plain Python and `pyserial`; `setup.bat` and `spi_host.bat` replace
the Linux scripts.

1. Install **Python 3** from python.org (tick "Add python.exe to PATH") and **Git for Windows**.
2. The USB-UART adapter needs its driver. CP210x and FTDI usually install automatically; a CH340 may need the WCH
   driver. Check Device Manager → Ports (COM & LPT): the adapter appears as `COMn`.
3. In a Command Prompt:
   ```
   git clone -b bootrom-flow https://github.com/Air-36/1TOPS_IITBBS.git
   cd 1TOPS_IITBBS\software\rpi4_spi_slave\host
   setup.bat
   spi_host check
   spi_host load images\step_test_mode0.bin
   spi_host stat
   ```
4. Windows lets only **one program** open a COM port at a time. Close HTerm, PuTTY or any terminal that has the
   Pi's adapter open before running `spi_host`. HTerm on the ZCU102's own port (CP2108) is fine: that's a different
   COM port.
5. If the adapter is not picked automatically: `spi_host ports`, then `spi_host check --port COM5`.
6. To verify the images after cloning (no `sha256sum` on Windows): `certutil -hashfile images\step_test_mode0.bin
   SHA256` and compare with `images\SHA256SUMS`.
