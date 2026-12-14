import sys
sys.path.insert(0, r'E:\Projects Directory\noctwave-app\tools')
from verify_commands import encode, hx, WBMSE

# Полные таблицы mcontrol (проверено на железе, HCI-логи)
CH1 = ["D5964C","D41F5D","D7846F","D60D7E","D1B20A","D03B1B","D3A029","D22938","DDDEC0","DC57D1"]
CH2 = ["A5113F","A4982E","A7031C","A68A0D","A13579","A0BC68","A3275A","A2AE4B","AD59B3","ACD0A2"]
ALL_STOP = "E5157D"

def find_byte_for(target):
    for c in range(256):
        if hx(encode(WBMSE, [c]))[16:] == target:
            return c
    return None

print("=== mcontrol CH1 (толчки) -> байт ===")
for i, t in enumerate(CH1):
    b = find_byte_for(t)
    print(f"idx{i}: {t} -> {hex(b) if b is not None else 'НЕ НАЙДЕН'}")
print("\n=== mcontrol CH2 (вибрация) -> байт ===")
for i, t in enumerate(CH2):
    b = find_byte_for(t)
    print(f"idx{i}: {t} -> {hex(b) if b is not None else 'НЕ НАЙДЕН'}")
print(f"\nALL_STOP {ALL_STOP} -> {hex(find_byte_for(ALL_STOP))}")

print("\n=== Карта 0x30..0x4F ===")
for c in range(0x30, 0x50):
    print(f"0x{c:02X} ({chr(c) if 32 <= c < 127 else '?'}) -> {hx(encode(WBMSE, [c]))[16:]}")
