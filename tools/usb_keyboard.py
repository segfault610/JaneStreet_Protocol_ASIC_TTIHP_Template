"""Host side of usb_device.pga: a USB boot keyboard. Handles the slow part of USB (descriptors).

Call poll() often. type_keys([0x04]) presses and releases the "a" key.
"""

ADDR = 0x7FF                               # data memory: device address, as in usb_device.pga
DATA0, DATA1 = 0xC3, 0x4B

DEVICE = bytes([18, 1, 0x10, 0x01, 0, 0, 0, 8, 0x09, 0x12, 0x01, 0x00, 0x00, 0x01, 0, 0, 0, 1])
REPORT = bytes([0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,
                0x75, 0x01, 0x95, 0x08, 0x81, 0x02, 0x95, 0x01, 0x75, 0x08, 0x81, 0x01, 0x95, 0x06, 0x75, 0x08,
                0x15, 0x00, 0x25, 0x65, 0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81, 0x00, 0xC0])
CONFIG = bytes([9, 2, 34, 0, 1, 1, 0, 0xA0, 50,
                9, 4, 0, 0, 1, 3, 1, 1, 0,
                9, 0x21, 0x11, 0x01, 0, 1, 0x22, len(REPORT), 0,
                7, 5, 0x81, 3, 8, 0, 10])


class Keyboard:
    def __init__(self, pg, lane):
        self.pg, self.lane = pg, lane
        self.events = b""
        self.reset()

    def reset(self):
        self.address = None                # new address, valid after the status packet
        self.answer = []                   # packets still to send on endpoint 0
        self.keys = []
        self.toggle1 = DATA0
        self.busy = False                  # the lane holds a packet
        self.configured = False

    def packet(self, endpoint, pid, data):
        self.pg.send(self.lane, bytes([endpoint, pid, len(data)]) + data + bytes(8 - len(data)))
        self.busy = True

    def reply(self, data, asked):
        """Cut an answer into packets of 8 bytes, DATA1 first."""
        data = data[:asked]
        parts = [data[i:i + 8] for i in range(0, len(data), 8)] or [b""]
        if len(data) < asked and data and len(data) % 8 == 0:
            parts.append(b"")
        pid = DATA1
        self.answer = []
        for p in parts:
            self.answer.append((pid, p))
            pid ^= DATA0 ^ DATA1

    def setup(self, s):
        kind, request, value, length = s[0], s[1], s[2] | s[3] << 8, s[6] | s[7] << 8
        if request == 6:                   # GET_DESCRIPTOR
            self.reply({1: DEVICE, 2: CONFIG, 0x22: REPORT}.get(value >> 8, b""), length)
        elif kind & 0x80:                  # other reads: zeros
            self.reply(bytes(length), length)
        else:
            if request == 5:
                self.address = value & 127
            if request == 9 and kind == 0:
                self.configured = True
                self.toggle1 = DATA0
            self.reply(b"", 0)

    def type_keys(self, codes):
        for c in codes:
            self.keys += [bytes([0, 0, c, 0, 0, 0, 0, 0]), bytes(8)]

    def poll(self):
        self.events += self.pg.recv(self.lane)
        while self.events:
            e = self.events[0]
            if e == 0x00:
                self.events = self.events[1:]
                self.reset()
            elif e == 0xD2:
                self.events = self.events[1:]
                self.busy = False
                if self.address is not None and not self.answer:
                    self.pg.mem_write(ADDR, bytes([self.address]))
                    self.address = None
            elif len(self.events) >= 14:
                rec, self.events = self.events[:14], self.events[14:]
                if rec[0] == 0x2D and rec[13] == 0:
                    self.busy = False      # the lane dropped an older answer
                    self.setup(rec[2:10])
            else:
                break
        if not self.busy:
            if self.answer:
                self.packet(0, *self.answer.pop(0))
            elif self.configured and self.keys:
                self.packet(1, self.toggle1, self.keys.pop(0))
                self.toggle1 ^= DATA0 ^ DATA1
