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
        py3-psycopg2 \
        postgresql17-client \
        ca-certificates \
        openssh-server \
        openssh-client \
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && adduser -D -H -s /sbin/nologin app_svc \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /etc/nftables.d /opt/bekom-app

COPY common/sshd_config /etc/ssh/sshd_config
COPY app/server.py /opt/bekom-app/server.py
COPY app/nftables.conf /etc/nftables.d/host.nft
COPY app/entrypoint.sh /usr/local/bin/bekom-app-entrypoint.sh

RUN chmod 0644 /etc/ssh/sshd_config /etc/nftables.d/host.nft \
    && chmod 0755 /opt/bekom-app/server.py /usr/local/bin/bekom-app-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/bekom-app-entrypoint.sh"]
