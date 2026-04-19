#!/bin/bash
# =============================================================================
#  syn.sh — Run Quartus synthesis via Docker
#
#  Usage:
#    ./syn.sh              # full compile (analysis + synthesis + fitter + timing)
#    ./syn.sh --analysis   # just analysis (fast — checks for errors)
#
#  Requires: Docker Desktop running, raetro/quartus:20.1 image pulled
# =============================================================================

set -e

IMAGE="raetro/quartus:20.1"
PROJECT="risc_doom"
PROJ_DIR="quartus"

# Check Docker
if ! docker info >/dev/null 2>&1; then
    echo "Error: Docker is not running. Start Docker Desktop first."
    exit 1
fi

echo "=== Quartus Synthesis (Docker) ==="
echo "  Image: $IMAGE"
echo "  Project: $PROJECT"
echo "  Platform: linux/amd64 (x86 emulation on Apple Silicon)"
echo ""

if [ "$1" == "--analysis" ]; then
    echo "--- Running Analysis & Elaboration only ---"
    docker run --rm --platform linux/amd64 \
        -v "$(pwd):/work" -w /work/$PROJ_DIR \
        $IMAGE \
        quartus_map --read_settings_files=on --write_settings_files=off $PROJECT -c $PROJECT
    echo ""
    echo "=== Analysis complete ==="
else
    echo "--- Running full compile flow ---"
    echo "  (This takes 3-10 minutes on Apple Silicon)"
    echo ""
    docker run --rm --platform linux/amd64 \
        -v "$(pwd):/work" -w /work/$PROJ_DIR \
        $IMAGE \
        quartus_sh --flow compile $PROJECT
    echo ""
    echo "=== Synthesis complete ==="
    echo "  Bitstream: $PROJ_DIR/output_files/$PROJECT.sof"

    # Print resource usage summary
    if [ -f "$PROJ_DIR/output_files/$PROJECT.fit.summary" ]; then
        echo ""
        echo "--- Resource Usage ---"
        grep -E "Total logic|Total registers|Total pins|Total memory|Total PLLs" \
            "$PROJ_DIR/output_files/$PROJECT.fit.summary" 2>/dev/null || true
    fi
fi
