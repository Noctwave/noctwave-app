import sys
sys.path.insert(0, r'E:\Projects Directory\noctwave-app\tools')
from verify_commands import encode, hx, WBMSE

targets = {
    "Mode1 OS": "F41D7C", "Mode2 OS": "F7357F", "Mode3 OS": "F62D7E",
    "Mode4 OS": "F14579", "Mode5 OS": "F05D78", "Mode6 OS": "F3757B",
    "Mode7 OS": "F26D7A", "Mode8 OS": "FD4DF1", "Mode9 OS": "FC55F0",
    "mcontrol CH1-1": "D41F5D", "mcontrol CH2-1": "A4982E",
}

# 1) поиск по всем однобайтовым payload
found1 = {}
for c in range(256):
    cmd = hx(encode(WBMSE, [c]))[16:]
    if cmd in targets.values():
        for name, t in targets.items():
            if t == cmd:
                found1.setdefault(name, []).append(hex(c))

# 2) поиск по двум байтам (0x11..0x19 + второй байт)
found2 = {}
for first in range(256):
    for second in range(256):
        cmd = hx(encode(WBMSE, [first, second]))[16:]
        for name, t in targets.items():
            if t == cmd:
                found2.setdefault(name, []).append((hex(first), hex(second)))

print("=== Найдено однобайтовым payload ===")
for name, t in targets.items():
    print(f"{name:16} {t}  bytes={found1.get(name, '—')}")

print("\n=== Найдено двухбайтовым payload (если нет 1-байт) ===")
for name, t in targets.items():
    if name not in found1:
        b2 = found2.get(name, [])
        print(f"{name:16} {t}  pairs={b2[:3] if b2 else '—'}")

print("\n=== Наш текущий набор режимов (0x01..0x09) ===")
for c in range(0x01, 0x0A):
    print(f"0x{c:02X} -> {hx(encode(WBMSE, [c]))[16:]}")
print("\n=== Предлагаемый набор режимов (0x11..0x19) ===")
for c in range(0x11, 0x1A):
    print(f"0x{c:02X} -> {hx(encode(WBMSE, [c]))[16:]}")
