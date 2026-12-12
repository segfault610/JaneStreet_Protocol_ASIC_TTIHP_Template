"""Small helpers that pack data the way the lane programs expect it. Used by tests and hosts."""


def eth_frame(dst, src, ethertype, payload):
    """Queue bytes for eth_tx.pga. Pads the payload to the minimum length; no CRC, the lane adds it."""
    f = bytes(dst) + bytes(src) + bytes([ethertype >> 8, ethertype & 255]) + bytes(payload)
    f += bytes(max(0, 60 - len(f)))
    return bytes([len(f) & 255, len(f) >> 8]) + f


def can_frame(ident, data):
    """Queue bytes for can_tx.pga: a standard CAN frame (11-bit identifier)."""
    bits = [0] + [(ident >> i) & 1 for i in range(10, -1, -1)] + [0, 0, 0]      # start, id, RTR, IDE, r0
    bits += [(len(data) >> i) & 1 for i in range(3, -1, -1)]
    for b in data:
        bits += [(b >> i) & 1 for i in range(7, -1, -1)]
    out = [len(bits)]
    bits += [0] * (-len(bits) % 8)
    for i in range(0, len(bits), 8):
        v = 0
        for x in bits[i:i + 8]:
            v = v << 1 | x
        out.append(v)
    return bytes(out)
