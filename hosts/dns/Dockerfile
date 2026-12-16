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
        nftables \
        openssl \
        procps \
        python3 \
        ca-certificates \
        openssh-server \
        openssh-client \
        unbound \
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && rm -f /etc/ssh/ssh_host_* \
    && install -d -m 750 -o unbound -g unbound /var/log/unbound /run/unbound \
    && mkdir -p /etc/nftables.d /etc/unbound/profiles/dns01 /etc/unbound/profiles/dns02

COPY sshd_config /etc/ssh/sshd_config
COPY entrypoint.sh /usr/local/bin/bekom-dns-entrypoint.sh
COPY dns01/unbound.conf /etc/unbound/profiles/dns01/unbound.conf
COPY dns01/zone-bekom.conf /etc/unbound/zone-bekom.conf
COPY dns01/nftables.conf /etc/nftables.d/dns01.nft
COPY dns01/rsyslog-siem.conf.example /etc/unbound/rsyslog-siem.conf.example
COPY dns02/unbound.conf /etc/unbound/profiles/dns02/unbound.conf
COPY dns02/nftables.conf /etc/nftables.d/dns02.nft

RUN chmod 0644 /etc/ssh/sshd_config \
        /etc/unbound/zone-bekom.conf \
        /etc/unbound/profiles/dns01/unbound.conf \
        /etc/unbound/profiles/dns02/unbound.conf \
        /etc/nftables.d/dns01.nft \
        /etc/nftables.d/dns02.nft \
    && chmod 0755 /usr/local/bin/bekom-dns-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/bekom-dns-entrypoint.sh"]
