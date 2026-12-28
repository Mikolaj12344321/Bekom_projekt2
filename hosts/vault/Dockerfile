FROM bekom/host-base:1.0

RUN install -d -m 0700 /var/lib/bekom-vault

COPY nftables.conf /etc/nftables.d/host.nft
RUN chmod 0644 /etc/nftables.d/host.nft
