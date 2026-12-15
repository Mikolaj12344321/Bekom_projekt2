FROM alpine:3.22

RUN apk add --no-cache \
    python3 \
    iproute2 \
    iputils \
    curl \
    bind-tools \
    tcpdump \
    netcat-openbsd

COPY probe.py /opt/probe.py

CMD ["sleep", "2147483647"]
