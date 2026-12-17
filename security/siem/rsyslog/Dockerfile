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
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/log/bekom /etc/rsyslog-certs

COPY rsyslog-siem.conf /etc/rsyslog.conf

CMD ["rsyslogd", "-n", "-f", "/etc/rsyslog.conf"]