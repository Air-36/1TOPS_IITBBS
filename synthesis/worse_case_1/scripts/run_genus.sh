#!/bin/bash

set -e
set -o pipefail

# Move to synthesis directory
cd "$(dirname "$0")/.."

# Create log directory
mkdir -p runs/logs

# Unique timestamp
RUN_ID=$(date +%Y%m%d_%H%M%S)

export FREQ_MHZ="${FREQ_MHZ:-400}"

LOG_PREFIX="runs/logs/genus_ss_${FREQ_MHZ}MHz_${RUN_ID}"

echo "Target frequency: ${FREQ_MHZ} MHz"

# Check Genus availability
if ! command -v genus >/dev/null 2>&1; then
    echo "ERROR: Load the Genus module first."
    exit 1
fi

echo "Starting worst-case SS synthesis"
echo "Log prefix: $LOG_PREFIX"

# Run Genus and capture terminal output
genus -no_gui \
      -files scripts/synth_ss.tcl \
      -log "$LOG_PREFIX" \
      2>&1 | tee "${LOG_PREFIX}_terminal.log"

echo "Genus execution finished."
