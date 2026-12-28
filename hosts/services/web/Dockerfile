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
        nginx \
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /etc/nftables.d /var/www/public

COPY common/sshd_config /etc/ssh/sshd_config
COPY web/nginx.conf /etc/nginx/nginx.conf
COPY web/public/index.html /var/www/public/index.html
COPY web/nftables.conf /etc/nftables.d/host.nft
COPY web/entrypoint.sh /usr/local/bin/bekom-web-entrypoint.sh

RUN chmod 0644 /etc/ssh/sshd_config /etc/nginx/nginx.conf /var/www/public/index.html /etc/nftables.d/host.nft \
    && chmod 0755 /var/www /var/www/public /usr/local/bin/bekom-web-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/bekom-web-entrypoint.sh"]
