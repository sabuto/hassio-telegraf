# syntax=docker/dockerfile:1
# Base image per architecture. The Supervisor (>= 2026.04) and the
# home-assistant/builder actions only pass BUILD_ARCH, so the Dockerfile owns
# its bases. BuildKit only pulls the stage that is selected.
#   64-bit: current hassio-addons debian-base.
#   32-bit: debian-base 8.1.4, the last release that publishes armhf, armv7 and
#           i386 (9.0.0 dropped them). It is Debian 13 (trixie) as well.
ARG BUILD_ARCH=amd64

FROM ghcr.io/hassio-addons/debian-base/amd64:9.6.0 AS base-amd64
FROM ghcr.io/hassio-addons/debian-base/aarch64:9.6.0 AS base-aarch64
FROM ghcr.io/hassio-addons/debian-base/armv7:8.1.4 AS base-armv7
FROM ghcr.io/hassio-addons/debian-base/armhf:8.1.4 AS base-armhf
FROM ghcr.io/hassio-addons/debian-base/i386:8.1.4 AS base-i386

# hadolint ignore=DL3006
FROM base-${BUILD_ARCH}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# renovate: datasource=github-releases depName=influxdata/telegraf
ARG TELEGRAF_VERSION=1.41.0

# InfluxData's package signing key (primary 24C975CBA61A024EE1B631787C3D57159FC2F927).
COPY influxdata-archive.key /usr/share/keyrings/influxdata-archive.key

# The .deb is chosen by the base image's dpkg ABI, not by BUILD_ARCH:
# hassio-addons' "armhf" base is Debian armel (ARMv6-safe), "armv7" is armhf.
# hadolint ignore=DL3008
RUN \
    apt-get update \
    && apt-get install -y --no-install-recommends \
        ipmitool \
        iputils-ping \
        lm-sensors \
        procps \
        smartmontools \
        snmp \
    && deb="telegraf_${TELEGRAF_VERSION}-1_$(dpkg --print-architecture).deb" \
    && curl -fsSL -o "/tmp/${deb}" \
        "https://dl.influxdata.com/telegraf/releases/${deb}" \
    && curl -fsSL -o "/tmp/${deb}.asc" \
        "https://dl.influxdata.com/telegraf/releases/${deb}.asc" \
    && sqv --keyring /usr/share/keyrings/influxdata-archive.key \
        "/tmp/${deb}.asc" "/tmp/${deb}" \
    && test "$(dpkg-deb -f "/tmp/${deb}" Package)" = telegraf \
    && test "$(dpkg-deb -f "/tmp/${deb}" Version)" = "${TELEGRAF_VERSION}-1" \
    && test "$(dpkg-deb -f "/tmp/${deb}" Architecture)" = "$(dpkg --print-architecture)" \
    && dpkg --install "/tmp/${deb}" \
    && telegraf --version \
    && rm -rf \
        /tmp/* \
        /var/cache/apt/* \
        /var/lib/apt/lists/* \
        /var/log/*

COPY rootfs /

# The SNMP input (netsnmp translator) also reads MIBs from /share/snmp/mibs;
# the leading "+" keeps net-snmp's default directories.
ENV MIBDIRS=+/share/snmp/mibs

EXPOSE 9273/tcp

ARG BUILD_ARCH
ARG BUILD_VERSION
LABEL \
    io.hass.name="Telegraf" \
    io.hass.description="Telegraf metrics agent for Home Assistant" \
    io.hass.arch="${BUILD_ARCH}" \
    io.hass.type="addon" \
    io.hass.version="${BUILD_VERSION}" \
    maintainer="Sacrementus" \
    org.opencontainers.image.title="Telegraf" \
    org.opencontainers.image.description="Telegraf metrics agent for Home Assistant" \
    org.opencontainers.image.authors="Sacrementus" \
    org.opencontainers.image.licenses="MIT" \
    org.opencontainers.image.source="https://github.com/sabuto/hassio-telegraf" \
    org.opencontainers.image.version="${BUILD_VERSION}"
