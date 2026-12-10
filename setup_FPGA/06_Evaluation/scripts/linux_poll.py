"""Linux client for the exclusive ShapeGEMM V2.1 polling device."""
import ctypes
import math
import os
import struct
import time

REQUEST = struct.Struct("=QIIII")
RX_ARM, RX_FINISH = 3, 4
READ, WRITE, TX, RECOVER = 0, 1, 2, 5
IOC_WRITE, IOC_READ_WRITE = 1, 3


def ioctl_number(command, direction):
    size = REQUEST.size if direction else 0
    return direction << 30 | size << 16 | ord("S") << 8 | command


class LinuxPollingTransport:
    def __init__(self, path="/dev/shapegemm-poll"):
        import fcntl

        self._ioctl = fcntl.ioctl
        self._fd = os.open(path, os.O_RDWR | os.O_CLOEXEC)
        self._ticket = None
        self._usable = True

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        os.close(self._fd)
        self._usable = False

    def _call(self, command, direction, *, address=0, length=0, deadline=None, offset=0, value=0):
        if not self._usable:
            raise RuntimeError("polling session failed; close and reopen before reloading coefficients")
        timeout = 0
        if deadline is not None:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("ShapeGEMM deadline")
            timeout = min(60000, math.ceil(remaining * 1000))
        args = bytearray(REQUEST.pack(address, length, timeout, offset, value))
        self._ioctl(self._fd, ioctl_number(command, direction), args)
        return REQUEST.unpack(args)

    def read32(self, offset):
        return self._call(READ, IOC_READ_WRITE, offset=offset)[4]

    def write32(self, offset, value):
        self._call(WRITE, IOC_WRITE, offset=offset, value=value)

    def send(self, frame, deadline):
        data = ctypes.create_string_buffer(bytes(frame), len(frame))
        self._call(TX, IOC_WRITE, address=ctypes.addressof(data), length=len(frame), deadline=deadline)

    def arm_receive(self, capacity, deadline):
        if self._ticket is not None:
            raise RuntimeError("receive already armed")
        self._call(RX_ARM, IOC_WRITE, length=capacity, deadline=deadline)
        self._ticket = object()
        self._capacity = capacity
        return self._ticket

    def finish_receive(self, ticket, deadline):
        if ticket is None or ticket is not self._ticket:
            raise RuntimeError("invalid receive ticket")
        data = ctypes.create_string_buffer(self._capacity)
        _, length, *_ = self._call(RX_FINISH, IOC_READ_WRITE, address=ctypes.addressof(data),
                                    length=self._capacity, deadline=deadline)
        self._ticket = None
        return data.raw[:length]

    def quarantine(self):
        if self._usable:
            try:
                self._ioctl(self._fd, ioctl_number(RECOVER, 0))
            except OSError:
                pass
            finally:
                self._usable = False

