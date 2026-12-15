FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        iproute2 \
        iputils-ping \
        nftables \
        iptables \
        tcpdump \
        conntrack \
        wireguard-tools \
        procps \
        ethtool \
        curl \
        netcat-openbsd \
        traceroute \
        ulogd2 \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

CMD ["sleep", "infinity"]
