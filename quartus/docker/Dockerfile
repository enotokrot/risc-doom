# =============================================================================
#  Quartus Prime Lite 20.1 — Cyclone IV support only
#
#  Build:
#    cd quartus/docker
#    docker build --platform linux/amd64 -t quartus-lite .
#
#  This downloads ~2 GB from Intel. Takes 10-20 minutes on first build.
#
#  Usage:
#    docker run --rm --platform linux/amd64 \
#      -v $(pwd):/work -w /work \
#      quartus-lite quartus_sh --flow compile quartus/risc_doom
# =============================================================================

FROM --platform=linux/amd64 ubuntu:20.04

ENV DEBIAN_FRONTEND=noninteractive
ENV QUARTUS_ROOTDIR=/opt/intelFPGA_lite/20.1/quartus

# Dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    wget ca-certificates lib32z1 lib32stdc++6 libfontconfig1 \
    libsm6 libxrender1 libxext6 libfreetype6 libpng16-16 \
    && rm -rf /var/lib/apt/lists/*

# Download Quartus Prime Lite 20.1 (Cyclone IV edition only — smaller download)
# Intel direct download URLs (these are stable — Intel doesn't change them)
WORKDIR /tmp/quartus_install

RUN wget -q --show-progress \
    "https://downloads.intel.com/akdlm/software/acdsinst/20.1std.1/720/ib_tar/Quartus-lite-20.1.1.720-linux.tar" \
    -O quartus.tar \
    && tar xf quartus.tar \
    && rm quartus.tar

# Run the installer in unattended mode — Cyclone IV device support only
RUN ./setup.sh --mode unattended \
    --installdir /opt/intelFPGA_lite/20.1 \
    --accept_eula 1 \
    --disable-components quartus_help,modelsim_ase,modelsim_ae,arria_lite,cyclone10lp,cyclonev,max,max10 \
    && rm -rf /tmp/quartus_install

# Add Quartus to PATH
ENV PATH="${QUARTUS_ROOTDIR}/bin:${PATH}"

WORKDIR /work
