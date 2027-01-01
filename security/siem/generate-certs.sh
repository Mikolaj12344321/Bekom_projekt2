#!/usr/bin/env bash
set -euo pipefail
umask 077

OUT_DIR="${BEKOM_SIEM_CERT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/certs}"
mkdir -p "$OUT_DIR"

if [[ -f "$OUT_DIR/ca.key" ]]; then
    echo "[WARN] Katalog $OUT_DIR zawiera juz certyfikaty. Usun go recznie, aby wygenerowac od nowa."
    exit 1
fi

gen_leaf() {
    local NAME="$1"
    local CN="$2"
    local SAN="$3"
    local EKU="$4"

    openssl req -newkey rsa:2048 -nodes \
        -keyout "$OUT_DIR/${NAME}.key" \
        -out "$OUT_DIR/${NAME}.csr" \
        -subj "/CN=${CN}"

    cat > "$OUT_DIR/${NAME}.ext" <<EOF
basicConstraints=CA:FALSE
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=${EKU}
subjectAltName=${SAN}
EOF

    openssl x509 -req \
        -in "$OUT_DIR/${NAME}.csr" \
        -CA "$OUT_DIR/ca.crt" \
        -CAkey "$OUT_DIR/ca.key" \
        -CAcreateserial \
        -out "$OUT_DIR/${NAME}.crt" \
        -days 365 -sha256 \
        -extfile "$OUT_DIR/${NAME}.ext"

    rm -f "$OUT_DIR/${NAME}.csr" "$OUT_DIR/${NAME}.ext"
    chmod 644 "$OUT_DIR/${NAME}.crt"
    chmod 600 "$OUT_DIR/${NAME}.key"
}

echo "=== Generowanie lokalnego CA ==="
openssl req -x509 -newkey rsa:4096 -nodes -days 365 -sha256 \
    -keyout "$OUT_DIR/ca.key" \
    -out "$OUT_DIR/ca.crt" \
    -subj "/CN=BEKOM-LAB-CA"
chmod 644 "$OUT_DIR/ca.crt"
chmod 600 "$OUT_DIR/ca.key"

echo "=== Certyfikat serwera SIEM-01 ==="
gen_leaf "siem01" "siem01.bekom.test" \
    "DNS:siem01.bekom.test,DNS:localhost,IP:10.10.60.10,IP:127.0.0.1" \
    "serverAuth"

echo "=== Certyfikaty klientow mTLS ==="
gen_leaf "fw-edge" "fw-edge.bekom.test" "DNS:fw-edge.bekom.test" "clientAuth"
gen_leaf "fw-internal" "fw-internal.bekom.test" "DNS:fw-internal.bekom.test" "clientAuth"
if [[ "${BEKOM_SIEM_INTEGRATED:-0}" != 1 ]]; then
    gen_leaf "test-client" "test-client.bekom.test" "DNS:test-client.bekom.test" "clientAuth"
fi

echo "[OK] Wygenerowano certyfikaty w $OUT_DIR"