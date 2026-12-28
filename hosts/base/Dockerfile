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
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /etc/nftables.d

COPY sshd_config /etc/ssh/sshd_config
COPY entrypoint.sh /usr/local/bin/bekom-entrypoint.sh

RUN chmod 0644 /etc/ssh/sshd_config \
    && chmod 0755 /usr/local/bin/bekom-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/bekom-entrypoint.sh"]
