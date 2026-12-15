# 1TOPS RISC-V SoC - ASIC Synthesis

## 1. Overview

Cadence Genus synthesis flow for the 1TOPS RISC-V SoC
using TSMC 28nm technology and real SRAM/ROM macros.

- Top module: riscv_soc_ahb
- Technology: TSMC 28nm
- Process corner: SS
- Voltage: 0.81 V
- Temperature: 125 C
- Default frequency: 100 MHz
- Tool: Cadence Genus 25.12

## 2. Directory Structure

- scripts/          : Synthesis and library setup scripts
- constraints/      : Timing constraints
- memory_wrappers/  : ASIC SRAM and ROM wrappers
- rtl_files.f       : Original RTL file list
- rtl_files_asic.f  : ASIC-specific RTL file list
- results/          : Selected synthesis outputs
- runs/             : Generated runs and logs (not tracked)
- fv/               : Formal verification data (not tracked)

The original RTL under source/ is referenced using relative
paths and is not modified by this synthesis flow.

## 3. Prerequisites

- Access to Cadence Genus and a valid license
- Authorized access to TSMC 28nm libraries
- Generated SRAM and boot ROM macros

Required memories:

- SRAM: 8192 x 32, M8 (32 KB), used twice
- ROM: 1024 x 32, M16 (4 KB), used once

Generate these macros using the authorized TSMC memory
compiler. The ROM must contain the SoC boot program,
with unused locations padded as required by the original RTL.

Proprietary memory models and technology libraries are
not included in this repository.

## 4. Library Configuration

Default library paths are defined in:

    synthesis/scripts/libraries_ss.tcl

Users can override these paths without editing the script:

```bash
export STD_LIB="/absolute/path/to/standard_cell_ss.lib"
export SRAM_LIB="/absolute/path/to/sram_ss.lib"
export ROM_LIB="/absolute/path/to/rom_ss.lib"
```

All libraries must match the required process corner and
memory macro configuration.

## 5. Running Synthesis

Load the appropriate Cadence Genus module available
on your server.

```bash
module avail 2>&1 | grep -i genus
```

After loading the module, verify availability:

```bash
command -v genus
```

Run the following commands from the repository root.

### Default 100 MHz

```bash
bash synthesis/scripts/run_genus.sh
```

### 500 MHz

```bash
FREQ_MHZ=500 bash synthesis/scripts/run_genus.sh
```

### 600 MHz

```bash
FREQ_MHZ=600 bash synthesis/scripts/run_genus.sh
```

The clock period and waveform are automatically calculated
from the target frequency.

The remaining timing constraints are unchanged and should
be reviewed for higher-frequency operation.

## 6. Generated Outputs

Each synthesis run creates a frequency-specific,
timestamped directory:

    synthesis/runs/ss_<frequency>MHz_<timestamp>/

Outputs include:

- Area and hierarchical area reports
- Power report
- Setup timing report
- QoR report
- Gate statistics
- Elaboration and final design checks
- Gate-level Verilog netlist
- Synthesized SDC

Full execution logs are retained locally under:

    synthesis/runs/logs/

Generated logs and temporary files are excluded from Git.

The automatically generated fv/ directory is currently
shared between runs and must be preserved separately
if needed for formal verification.

## 7. Baseline Synthesis Results

RTL commit:
c49463e932f4102012a384f1911032872a93c14e

Completed run: SS, 100 MHz, 11 December 2026.

| Parameter | Result |
|---|---:|
| Clock period | 10 ns |
| Total cell area | 137867.418 um2 |
| Total cell area | 0.137867 mm2 |
| Estimated power | 5.62349 mW |
| Setup slack | +4.2658 ns |
| Total negative setup slack | 0 |
| Leaf instances | 16955 |
| SRAM macros | 2 |
| ROM macros | 1 |
| Unresolved references | 0 |

Selected baseline outputs are available under:

    synthesis/results/SS_100MHz/

These are pre-layout synthesis estimates, not physical
design or sign-off results.

## 8. Current Status

Completed:

- Real SRAM and ROM macro integration
- ASIC-specific RTL file list
- SS corner synthesis at 100 MHz
- Area, power and setup timing reports
- Gate-level netlist and SDC generation
- Configurable frequency and library paths

Pending:

- Runtime validation of the updated configurable scripts
- Synthesis at 500 MHz and 600 MHz
- Integration of the latest RTL and overall top wrapper
- Hold timing and timing constraint coverage verification
- Investigation of three multidriven leaf pins
- Memory functional simulation
- Conformal LEC verification

## 9. Repository Policy

Commit only required input scripts, constraints, RTL wrappers,
documentation and selected permitted outputs.

Do not commit proprietary PDK files, generated memory
libraries, complete execution logs, temporary databases
or redundant synthesis artifacts.
