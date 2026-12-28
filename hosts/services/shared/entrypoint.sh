#!/usr/bin/env bash

set -Eeuo pipefail

mkdir -p /run /run/samba /var/log/samba /var/lib/samba/private
install -d -m 700 -o admin -g admin /home/admin/.ssh
install -d -m 750 -o smb_user -g smb_user /srv/samba/office

if [[ ! -f /srv/samba/office/README-BEKOM.txt ]]; then
    cat > /srv/samba/office/README-BEKOM.txt <<'EOF'
Repozytorium plikowe BEKOM (SHARED-01, SMB3, wymagane uwierzytelnianie).
EOF
    chown smb_user:smb_user /srv/samba/office/README-BEKOM.txt
    chmod 640 /srv/samba/office/README-BEKOM.txt
fi

if [[ ! -s /etc/ssh/ssh_host_ed25519_key ]]; then
    ssh-keygen -q -t ed25519 -N "" -f /etc/ssh/ssh_host_ed25519_key
fi
rm -f /etc/ssh/ssh_host_rsa_key* /etc/ssh/ssh_host_ecdsa_key*

if [[ -s /run/bekom-secrets/smb_user.pass ]]; then
    SMB_PASS="$(tr -d '\r\n' < /run/bekom-secrets/smb_user.pass)"
else
    SMB_PASS="$(openssl rand -hex 16)"
fi

printf '%s\n%s\n' "$SMB_PASS" "$SMB_PASS" | smbpasswd -s -a smb_user >/dev/null
smbpasswd -e smb_user >/dev/null

testparm -s /etc/samba/smb.conf >/dev/null
/usr/sbin/sshd -t

/usr/sbin/sshd -E /var/log/sshd.log
/usr/sbin/smbd --foreground --no-process-group --configfile=/etc/samba/smb.conf &
SMBD_PID=$!

stop_handler() {
    kill "$SMBD_PID" 2>/dev/null || true
    if [[ -f /run/sshd.pid ]]; then
        kill "$(cat /run/sshd.pid)" 2>/dev/null || true
    fi
    exit 0
}

trap stop_handler TERM INT

wait "$SMBD_PID"
