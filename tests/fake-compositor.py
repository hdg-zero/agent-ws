#!/usr/bin/python3 -I
"""Compositeur Wayland factice pour les tests : registre, synchronisation et security-context-v1.

Usage : fake-compositor.py <socket> [--no-security-context]
"""

import array
import os
import select
import socket
import struct
import sys
import threading

MANAGER = "wp_security_context_manager_v1"
PRIVILEGED = ["zwlr_screencopy_manager_v1", "zwp_virtual_keyboard_manager_v1"]
COMMON = ["wl_compositor", "wl_shm", "wl_seat", "xdg_wm_base"]


def event(obj, opcode, args=b""):
    return struct.pack("=IHH", obj, opcode, 8 + len(args)) + args


def serve(sock, names):
    objects, buffer, fds, context_fds = {1: "display"}, b"", [], []
    while True:
        try:
            data, ancillary, _, _ = sock.recvmsg(65536, socket.CMSG_SPACE(64))
        except OSError:
            return
        if not data:
            return
        for _, _, payload in ancillary:
            fds += array.array("i", payload)
        buffer += data
        while len(buffer) >= 8 and len(buffer) >= struct.unpack_from("=IHH", buffer)[2]:
            obj, opcode, size = struct.unpack_from("=IHH", buffer)
            args, buffer = buffer[8:size], buffer[size:]
            kind = objects.get(obj)
            if kind == "display" and opcode == 0:
                sock.sendall(event(struct.unpack("=I", args)[0], 0, struct.pack("=I", 0)))
            elif kind == "display" and opcode == 1:
                objects[struct.unpack("=I", args)[0]] = "registry"
                for number, name in enumerate(names, 1):
                    text = name.encode() + b"\0"
                    text = struct.pack("=I", len(text)) + text + b"\0" * (-len(text) % 4)
                    sock.sendall(event(2, 0, struct.pack("=I", number) + text + struct.pack("=I", 1)))
            elif kind == "registry":
                objects[struct.unpack("=I", args[-4:])[0]] = names[struct.unpack_from("=I", args)[0] - 1]
            elif kind == MANAGER and opcode == 1:
                objects[struct.unpack("=I", args)[0]] = "context"
                context_fds, fds = fds[:2], fds[2:]
            elif kind == "context" and opcode == 4:
                threading.Thread(target=listen_restricted, args=context_fds, daemon=True).start()


def listen_restricted(listen_fd, close_fd):
    listener = socket.socket(fileno=listen_fd)
    while True:
        ready, _, _ = select.select([listener, close_fd], [], [])
        if close_fd in ready:
            listener.close()
            os.close(close_fd)
            return
        client, _ = listener.accept()
        threading.Thread(target=serve, args=(client, COMMON), daemon=True).start()


def main():
    names = COMMON + PRIVILEGED
    if "--no-security-context" not in sys.argv:
        names = names + [MANAGER]
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(sys.argv[1])
    os.chmod(sys.argv[1], 0o755)
    listener.listen(16)
    while True:
        client, _ = listener.accept()
        threading.Thread(target=serve, args=(client, names), daemon=True).start()


main()
