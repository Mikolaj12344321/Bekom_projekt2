FROM bekom/host-base:1.0

RUN apk add --no-cache \
        postgresql-client \
        samba-client \
    && adduser -D -s /bin/bash worker

COPY nftables.conf /etc/nftables.d/host.nft
RUN chmod 0644 /etc/nftables.d/host.nft
