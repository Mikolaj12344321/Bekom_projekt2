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
        samba-server \
        samba-common-tools \
        samba-client \
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && adduser -D -H -s /sbin/nologin smb_user \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /etc/nftables.d /srv/samba/office

COPY common/sshd_config /etc/ssh/sshd_config
COPY shared/smb.conf /etc/samba/smb.conf
COPY shared/nftables.conf /etc/nftables.d/host.nft
COPY shared/entrypoint.sh /usr/local/bin/bekom-shared-entrypoint.sh

RUN chmod 0644 /etc/ssh/sshd_config /etc/samba/smb.conf /etc/nftables.d/host.nft \
    && chmod 0755 /usr/local/bin/bekom-shared-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/bekom-shared-entrypoint.sh"]
