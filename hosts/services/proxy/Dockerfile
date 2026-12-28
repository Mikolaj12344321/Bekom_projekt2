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
        apache2-utils \
        procps \
        python3 \
        ca-certificates \
        openssh-server \
        openssh-client \
        nginx \
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /etc/nftables.d

COPY common/sshd_config /etc/ssh/sshd_config
COPY proxy/nginx.conf /etc/nginx/nginx.conf
COPY proxy/nftables.conf /etc/nftables.d/host.nft
COPY proxy/entrypoint.sh /usr/local/bin/bekom-proxy-entrypoint.sh

RUN chmod 0644 /etc/ssh/sshd_config /etc/nginx/nginx.conf /etc/nftables.d/host.nft \
    && chmod 0755 /usr/local/bin/bekom-proxy-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/bekom-proxy-entrypoint.sh"]
