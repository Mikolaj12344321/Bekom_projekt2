#!/usr/bin/env python3

import argparse
import socket
import socketserver
import threading
import time
import sys

REQUEST = b"BEKOM-TEST"
RESPONSE = b"BEKOM-OK"


class TCPHandler(socketserver.BaseRequestHandler):

    def handle(self):
        self.request.settimeout(3)
        data = b""

        while len(data) < len(REQUEST):
            chunk = self.request.recv(1024)
            if not chunk:
                break
            data += chunk

        if data == REQUEST:
            self.request.sendall(RESPONSE)


class UDPHandler(socketserver.BaseRequestHandler):

    def handle(self):
        data, sock = self.request

        if data == REQUEST:
            sock.sendto(RESPONSE, self.client_address)


class TCPServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


class UDPServer(socketserver.ThreadingUDPServer):
    allow_reuse_address = True
    daemon_threads = True


def server(args):
    servers = []

    for port in args.tcp:
        srv = TCPServer(("0.0.0.0", port), TCPHandler)
        servers.append(srv)

    for port in args.udp:
        srv = UDPServer(("0.0.0.0", port), UDPHandler)
        servers.append(srv)

    for srv in servers:
        thread = threading.Thread(
            target=srv.serve_forever,
            daemon=True
        )
        thread.start()

        print(
            f"LISTEN {srv.server_address}",
            flush=True
        )

    while True:
        time.sleep(3600)


def client(args):
    socktype = (
        socket.SOCK_STREAM
        if args.protocol == "tcp"
        else socket.SOCK_DGRAM
    )

    try:
        with socket.socket(socket.AF_INET, socktype) as sock:
            sock.settimeout(args.timeout)

            if args.source:
                sock.bind((args.source, 0))

            sock.connect((args.host, args.port))
            sock.sendall(REQUEST)

            if args.protocol == "tcp":
                data = b""

                while len(data) < len(RESPONSE):
                    chunk = sock.recv(1024)
                    if not chunk:
                        break
                    data += chunk
            else:
                data = sock.recv(1024)

            if data != RESPONSE:
                print("ERROR: unexpected response")
                return 2

            print("ALLOW: BEKOM-OK")
            return 0

    except socket.timeout:
        print("TIMEOUT")
        return 1

    except OSError as exc:
        print(f"ERROR: {exc}")
        return 2


parser = argparse.ArgumentParser()

sub = parser.add_subparsers(dest="mode", required=True)

srv = sub.add_parser("server")
srv.add_argument("--tcp", nargs="*", type=int, default=[])
srv.add_argument("--udp", nargs="*", type=int, default=[])

cli = sub.add_parser("client")
cli.add_argument("protocol", choices=["tcp", "udp"])
cli.add_argument("host")
cli.add_argument("port", type=int)
cli.add_argument("--timeout", type=float, default=2)
cli.add_argument("--source")

args = parser.parse_args()

if args.mode == "server":
    server(args)
else:
    sys.exit(client(args))
