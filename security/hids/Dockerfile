# Nie zmieniamy oryginalnych obrazów hostów do testów modułowych.
FROM debian:bookworm-slim AS common
ENV DEBIAN_FRONTEND=noninteractive
ARG WAZUH_VERSION=4.14.11-1
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl gnupg bash iproute2 iputils-ping dnsutils netcat-openbsd \
    tcpdump traceroute nftables openssl procps python3 openssh-server openssh-client \
    sudo lsb-release \
    && curl --fail --silent --show-error --location https://packages.wazuh.com/key/GPG-KEY-WAZUH -o /tmp/wazuh.key \
    && gpg --batch --dearmor -o /usr/share/keyrings/wazuh.gpg /tmp/wazuh.key \
    && rm /tmp/wazuh.key \
    && chmod 644 /usr/share/keyrings/wazuh.gpg \
    && echo 'deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main' > /etc/apt/sources.list.d/wazuh.list \
    && useradd -m -s /bin/bash admin && usermod -p '*' admin \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /run/sshd /etc/nftables.d /var/spool/cron \
    && printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d \
    && rm -rf /var/lib/apt/lists/*

FROM common AS agent
ARG WAZUH_VERSION=4.14.11-1
RUN apt-get update && apt-get install -y --no-install-recommends "wazuh-agent=${WAZUH_VERSION}" \
    && rm -rf /var/lib/apt/lists/* \
    && : > /var/ossec/etc/client.keys \
    && rm -f /var/ossec/etc/authd.pass

FROM agent AS pc
RUN apt-get update && apt-get install -y --no-install-recommends postgresql-client smbclient \
    && useradd -m -s /bin/bash worker && rm -rf /var/lib/apt/lists/*
COPY files/sshd_config /etc/ssh/sshd_config
COPY files/pc.nft /etc/nftables.d/host.nft
COPY files/pc-entrypoint.sh /usr/local/bin/bekom-entrypoint.sh
RUN chmod 755 /usr/local/bin/bekom-entrypoint.sh
ENTRYPOINT ["/usr/local/bin/bekom-entrypoint.sh"]

FROM agent AS app
RUN apt-get update && apt-get install -y --no-install-recommends postgresql-client python3-psycopg2 \
    && useradd -r -M -s /usr/sbin/nologin app_svc \
    && rm -rf /var/lib/apt/lists/* && mkdir -p /opt/bekom-app
COPY files/sshd_config /etc/ssh/sshd_config
COPY files/app.nft /etc/nftables.d/host.nft
COPY files/app-server.py /opt/bekom-app/server.py
COPY files/app-entrypoint.sh /usr/local/bin/bekom-app-entrypoint.sh
RUN chmod 755 /usr/local/bin/bekom-app-entrypoint.sh
ENTRYPOINT ["/usr/local/bin/bekom-app-entrypoint.sh"]

FROM common AS manager
ARG WAZUH_VERSION=4.14.11-1
RUN apt-get update && apt-get install -y --no-install-recommends "wazuh-manager=${WAZUH_VERSION}" \
    && rm -rf /var/lib/apt/lists/* \
    && : > /var/ossec/etc/client.keys \
    && rm -f /var/ossec/etc/authd.pass /var/ossec/etc/sslmanager.cert /var/ossec/etc/sslmanager.key
CMD ["sleep", "infinity"]
