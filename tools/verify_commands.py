"""Брутфорс: какие байты команд дают известные эфирные пакеты.
Сверяем наш RfPayloadEncoder (порт Java) с таблицами OpenSpouse и mcontrol.
"""
MASK_PASS1 = 0x3F
MASK_PASS2 = 0x25
PREAMBLE = [0x71, 0x0F, 0x55]


def bit_reverse8(v):
    x = v & 0xFF
    r = 0
    for _ in range(8):
        r = (r << 1) | (x & 1)
        x >>= 1
    return r


def bit_reverse16(v):
    x = v & 0xFFFF
    r = 0
    for _ in range(16):
        r = (r << 1) | (x & 1)
        x >>= 1
    return r


def crc_step(v):
    x = v & 0xFFFF
    for _ in range(8):
        x = ((x << 1) ^ 0x1021) & 0xFFFF if (x & 0x8000) else (x << 1) & 0xFFFF
    return x


def crc16(addr, pay):
    c = 0xFFFF
    for i in range(len(addr) - 1, -1, -1):
        c = crc_step(((addr[i] & 0xFF) << 8) ^ c)
    for b in pay:
        c = crc_step(c ^ (bit_reverse8(b & 0xFF) << 8))
    return (~bit_reverse16(c)) & 0xFFFF


def lfsr_expand(k):
    return [1, (k >> 5) & 1, (k >> 4) & 1, (k >> 3) & 1, (k >> 2) & 1, (k >> 1) & 1, k & 1]


def lfsr(buf, n, st, off):
    for i in range(n):
        s0, s1, s2, s3, s4, s5, s6 = st[0], st[1], st[2], st[3], st[4], st[5], st[6]
        v12 = s2 ^ s5
        v14 = s1 ^ s4
        v15 = s6 ^ s3
        v16 = v15 ^ s0
        v17 = v12 ^ s6
        st[0], st[1], st[2], st[3] = v17, v16, v14, v12
        st[4] = s3 ^ v12
        st[5] = v16 ^ s4
        st[6] = v14 ^ s5
        d = buf[i + off] & 0xFF
        buf[i + off] = (
            ((d & 0x80) ^ ((v17 & 1) << 7)) |
            ((d & 0x40) ^ ((v16 & 1) << 6)) |
            ((d & 0x20) ^ ((v14 & 1) << 5)) |
            ((d & 0x10) ^ ((v12 & 1) << 4)) |
            ((d & 0x08) ^ ((v15 & 1) << 3)) |
            ((d & 0x04) ^ ((s4 & 1) << 2)) |
            ((d & 0x02) ^ ((s5 & 1) << 1)) |
            ((d & 0x01) ^ (s6 & 1))
        )


def encode(address, payload):
    al, pl = len(address), len(payload)
    bs = al + 18 + pl + 2
    buf = [0] * bs
    buf[15], buf[16], buf[17] = PREAMBLE
    for i in range(al):
        buf[al - 1 + 18 - i] = address[i] & 0xFF
    d = al + 18
    for i in range(pl):
        buf[d + i] = payload[i] & 0xFF
    for j in range(al + 3):
        buf[15 + j] = bit_reverse8(buf[15 + j])
    crc = crc16(address, payload)
    cp = d + pl
    buf[cp] = crc & 0xFF
    buf[cp + 1] = (crc >> 8) & 0xFF
    lfsr(buf, al + 2 + pl, lfsr_expand(MASK_PASS1), 18)
    lfsr(buf, bs, lfsr_expand(MASK_PASS2), 0)
    return bytes(buf[15:])


def hx(b):
    return b.hex().upper()


WBMSE = [0x77, 0x62, 0x4D, 0x53, 0x45]

print("Контрольный стоп wbMSE+0x00:", hx(encode(WBMSE, [0x00])))

# Полная карта: байт -> последние 3 байта (команда)
cmd_map = {}
for c in range(0, 0x40):
    full = encode(WBMSE, [c])
    cmd_map[full[8:].hex().upper()] = c

# Таблица OpenSpouse PROTOCOL.md (Mode 0..9)
openspouse = {
    0: "E5157D", 1: "F41D7C", 2: "F7357F", 3: "F62D7E", 4: "F14579",
    5: "F05D78", 6: "F3757B", 7: "F26D7A", 8: "FD4DF1", 9: "FC55F0",
}
print("\n=== OpenSpouse: какой байт даёт этот пакет ===")
for mode, cmd in openspouse.items():
    byte = cmd_map.get(cmd)
    print(f"Mode {mode}: {cmd} -> byte {hex(byte) if byte is not None else 'НЕ НАЙДЕН в 0x00..0x3F'}")

print("\n=== Байты 0x00..0x1F -> эфирная команда ===")
for c in range(0x00, 0x20):
    print(f"0x{c:02X} -> {hx(encode(WBMSE, [c]))[16:]}")
