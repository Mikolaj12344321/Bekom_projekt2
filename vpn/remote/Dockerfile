# REMOTE-01 - laptop pracownika zdalnego (BEKOM-08).
# Obraz bazowy hostów + klient WireGuard i lokalny firewall.
FROM alpine:3.22

RUN apk add --no-cache \
    bash \
    iproute2 \
    iputils \
    curl \
    bind-tools \
    netcat-openbsd \
    tcpdump \
    traceroute \
    python3 \
    ca-certificates \
    wireguard-tools-wg \
    nftables

CMD ["sleep", "2147483647"]
