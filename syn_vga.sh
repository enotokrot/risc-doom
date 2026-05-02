#!/bin/bash
# =============================================================================
#  syn_vga.sh — Synthesize the standalone VGA aliveness test
#
#  Outputs: quartus/output_files/vga_test.sof  (~15 sec compile)
# =============================================================================

set -e

IMAGE="raetro/quartus:20.1"
PROJECT="vga_test"
PROJ_DIR="quartus"

if ! docker info >/dev/null 2>&1; then
    echo "Error: Docker is not running. Start Docker Desktop first."
    exit 1
fi

echo "=== VGA Test Synthesis ==="
docker run --rm --platform linux/amd64 \
    -v "$(pwd):/work" -w /work/$PROJ_DIR \
    $IMAGE \
    quartus_sh --flow compile $PROJECT

# Convert SOF -> RBF for openFPGALoader
docker run --rm --platform linux/amd64 \
    -v "$(pwd):/work" -w /work/$PROJ_DIR \
    $IMAGE \
    quartus_cpf -c output_files/$PROJECT.sof output_files/$PROJECT.rbf

echo ""
echo "=== Done ==="
echo "  Program with: openFPGALoader --cable usb-blaster $PROJ_DIR/output_files/$PROJECT.rbf"
