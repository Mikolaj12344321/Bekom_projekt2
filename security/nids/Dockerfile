# Debian 13 provides Suricata 7 with separate livedev flow tracking.
FROM debian:trixie-slim
ENV DEBIAN_FRONTEND=noninteractive
RUN printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d \
    && apt-get update && apt-get install -y --no-install-recommends \
        suricata suricata-update python3-yaml python3 rsyslog rsyslog-gnutls \
        ca-certificates openssl iproute2 iputils-ping ethtool tcpdump procps \
        nftables openssh-server openssh-client curl netcat-openbsd bash \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -s /bin/bash admin && usermod -p '*' admin \
    && rm -f /etc/ssh/ssh_host_* \
    && (getent group suricata >/dev/null || groupadd --system suricata) \
    && (id suricata >/dev/null 2>&1 || useradd --system -g suricata -s /usr/sbin/nologin suricata) \
    && install -d -o suricata -g suricata -m 0750 /var/log/suricata \
    && mkdir -p /run/sshd /opt/bekom-nids
COPY local.rules /etc/suricata/bekom.rules
COPY configure.py /opt/bekom-nids/configure.py
COPY rsyslog.conf /opt/bekom-nids/rsyslog.conf
# Pobranie ET Open tylko przy budowie. Błąd pobrania jest błędem budowy.
RUN suricata-update --no-reload --no-test \
    && test -s /var/lib/suricata/rules/suricata.rules \
    && python3 /opt/bekom-nids/configure.py \
    && suricata -T -c /etc/suricata/suricata.yaml \
    && suricata -V \
    && sha256sum /var/lib/suricata/rules/suricata.rules /etc/suricata/bekom.rules \
        > /opt/bekom-nids/rules.sha256
CMD ["sleep", "infinity"]
