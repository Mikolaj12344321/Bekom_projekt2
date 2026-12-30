FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        rsyslog \
        rsyslog-gnutls \
        ca-certificates \
        openssl \
        netcat-openbsd \
        iproute2 \
        iputils-ping \
        curl \
        procps \
        openssh-server \
        nftables \
        python3 \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/log/bekom /etc/rsyslog-certs \
    && useradd -m -s /bin/bash admin \
    && usermod -p "*" admin \
    && rm -f /etc/ssh/ssh_host_*

COPY rsyslog-siem.conf /etc/rsyslog.conf
COPY dashboard.py /opt/bekom/dashboard.py

CMD ["rsyslogd", "-n", "-f", "/etc/rsyslog.conf"]