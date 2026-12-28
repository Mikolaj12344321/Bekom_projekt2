# Obraz modułu dostępu administracyjnego (BEKOM-09, A.SEC.11).
# JUMP-01 (bastion), ADMIN-01 (stacja administratora), hosty zarządzane.
FROM alpine:3.22

RUN apk add --no-cache \
        bash \
        iproute2 \
        iputils \
        netcat-openbsd \
        tcpdump \
        python3 \
        openssh-server \
        openssh-client \
    && adduser -D -s /bin/bash admin \
    && sed -i 's/^admin:!/admin:*/' /etc/shadow \
    && rm -f /etc/ssh/ssh_host_*

# Konto admin: brak hasła (logowanie wyłącznie kluczem; "*" zamiast "!"
# odblokowuje konto dla sshd bez PAM, nie ustawia hasła).
# Klucze hosta generowane przy wdrożeniu (access/scripts/deploy.sh).

CMD ["sleep", "2147483647"]
