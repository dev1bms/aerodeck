#!/usr/bin/env python3
"""Flash an STM32 through its ROM serial bootloader (ST application note AN3155) with pyserial.

Used for the Matek F405-HDTE when no USB data cable reaches the board: the board is started with
BOOT held, its USART1 pads (TX1/RX1) go to a USB-serial bridge, 8 data bits, even parity.

    stm32_uart_flash.py PORT probe
    stm32_uart_flash.py PORT write  FILE.bin     # mass erase, write at 0x08000000
    stm32_uart_flash.py PORT verify FILE.bin     # read back and compare
    stm32_uart_flash.py PORT unprotect           # only if "probe" reports read protection
"""
import sys
import time

import serial

ACK, NACK = 0x79, 0x1F
BASE = 0x08000000
BLOCK = 256


class BootError(IOError):
    pass


class Boot:
    def __init__(self, port, baud=115200):
        self.s = serial.Serial(port, baud, bytesize=8, parity=serial.PARITY_EVEN, stopbits=1, timeout=1)

    def _ack(self, timeout=1.0, what=""):
        self.s.timeout = timeout
        b = self.s.read(1)
        if not b:
            raise BootError("no answer (%s)" % what)
        if b[0] == NACK:
            raise BootError("NACK (%s)" % what)
        if b[0] != ACK:
            raise BootError("unexpected byte 0x%02X (%s)" % (b[0], what))

    def sync(self):
        """Returns 'fresh' (first 0x7F after reset), 'already' (bootloader was synced) or None."""
        for _ in range(3):
            self.s.reset_input_buffer()
            self.s.write(b"\x7f")
            self.s.timeout = 0.5
            b = self.s.read(1)
            if b and b[0] == ACK:
                return "fresh"
            if b and b[0] == NACK:
                return "already"
        return None

    def _cmd(self, c, timeout=1.0):
        self.s.write(bytes([c, c ^ 0xFF]))
        self._ack(timeout, "command 0x%02X" % c)

    def _addr(self, a):
        b = a.to_bytes(4, "big")
        self.s.write(b + bytes([b[0] ^ b[1] ^ b[2] ^ b[3]]))
        self._ack(1.0, "address 0x%08X" % a)

    def get(self):
        self._cmd(0x00)
        self.s.timeout = 1
        n = self.s.read(1)[0]
        data = self.s.read(n + 1)
        self._ack(1.0, "end of get")
        return data[0], list(data[1:])

    def get_id(self):
        self._cmd(0x02)
        self.s.timeout = 1
        n = self.s.read(1)[0]
        data = self.s.read(n + 1)
        self._ack(1.0, "end of get id")
        return int.from_bytes(data, "big")

    def read(self, a, n):
        self._cmd(0x11)
        self._addr(a)
        self.s.write(bytes([n - 1, (n - 1) ^ 0xFF]))
        self._ack(1.0, "read length")
        self.s.timeout = 2
        d = self.s.read(n)
        if len(d) != n:
            raise BootError("short read at 0x%08X: %d of %d" % (a, len(d), n))
        return d

    def write(self, a, data):
        assert 1 <= len(data) <= BLOCK and len(data) % 4 == 0
        self._cmd(0x31)
        self._addr(a)
        n = len(data) - 1
        cs = n
        for x in data:
            cs ^= x
        self.s.write(bytes([n]) + data + bytes([cs]))
        self._ack(3.0, "write at 0x%08X" % a)

    def mass_erase(self, commands):
        if 0x44 in commands:                      # extended erase: 0xFFFF = whole flash
            self._cmd(0x44)
            self.s.write(b"\xff\xff\x00")
        else:                                     # legacy erase: 0xFF = whole flash
            self._cmd(0x43)
            self.s.write(b"\xff\x00")
        self._ack(90.0, "mass erase")

    def unprotect(self):
        self._cmd(0x92)
        self._ack(90.0, "readout unprotect")      # the chip erases itself and resets


def chunks(data):
    for off in range(0, len(data), BLOCK):
        yield off, data[off:off + BLOCK]


def pad4(data):
    return data + b"\xff" * (-len(data) % 4)


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    port, mode = sys.argv[1], sys.argv[2]
    b = Boot(port)
    state = b.sync()
    if state is None:
        sys.exit("no answer from the bootloader: check BOOT, power, TX/RX and ground")
    version, commands = b.get()
    pid = b.get_id()
    print("bootloader %d.%d, chip id 0x%03X, sync %s" % (version >> 4, version & 15, pid, state), flush=True)

    if mode == "probe":
        try:
            head = b.read(BASE, 16)
            print("read ok, first bytes at 0x%08X: %s" % (BASE, head.hex()))
        except BootError as e:
            print("read refused (%s): flash is read protected" % e)
        return
    if mode == "unprotect":
        b.unprotect()
        print("unprotected: the chip erased itself and reset; start it with BOOT again")
        return

    data = pad4(open(sys.argv[3], "rb").read())
    total = len(data)
    t0 = time.time()
    if mode == "write":
        print("mass erase ...", flush=True)
        b.mass_erase(commands)
        print("erased in %.1f s" % (time.time() - t0), flush=True)
        skipped = 0
        for off, blk in chunks(data):
            if blk.count(0xFF) == len(blk):       # erased flash already reads 0xFF
                skipped += 1
            else:
                b.write(BASE + off, blk)
            if off % (BLOCK * 256) == 0:
                print("write %3d %%  %.0f s" % (100 * off // total, time.time() - t0), flush=True)
        print("written %d bytes in %.0f s (%d empty blocks skipped)" % (total, time.time() - t0, skipped))
    elif mode == "verify":
        bad = 0
        for off, blk in chunks(data):
            got = b.read(BASE + off, len(blk))
            if got != blk:
                bad += 1
                if bad <= 5:
                    print("MISMATCH at 0x%08X" % (BASE + off), flush=True)
            if off % (BLOCK * 256) == 0:
                print("verify %3d %%  %.0f s" % (100 * off // total, time.time() - t0), flush=True)
        print("VERIFY %s: %d bytes compared, %d bad blocks, %.0f s" % ("OK" if bad == 0 else "FAILED", total, bad, time.time() - t0))
        sys.exit(0 if bad == 0 else 1)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
