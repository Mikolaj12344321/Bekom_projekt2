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
        postgresql17 \
        postgresql17-client \
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /etc/nftables.d /etc/bekom /var/lib/postgresql/data \
    && chown -R postgres:postgres /var/lib/postgresql

COPY common/sshd_config /etc/ssh/sshd_config
COPY db/pg_hba.conf /etc/bekom/pg_hba.conf
COPY db/init-bekom.sql /etc/bekom/init-bekom.sql
COPY db/nftables.conf /etc/nftables.d/host.nft
COPY db/entrypoint.sh /usr/local/bin/bekom-db-entrypoint.sh

RUN chmod 0644 /etc/ssh/sshd_config /etc/bekom/pg_hba.conf /etc/bekom/init-bekom.sql /etc/nftables.d/host.nft \
    && chmod 0755 /usr/local/bin/bekom-db-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/bekom-db-entrypoint.sh"]
