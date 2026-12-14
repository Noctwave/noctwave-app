import sys
sys.path.insert(0, r'E:\Projects Directory\noctwave-app\tools')
from verify_commands import encode, hx, WBMSE

print("=== Полная карта байтов 0x00..0x4F ===")
for c in range(0x00, 0x50):
    print(f"0x{c:02X} -> {hx(encode(WBMSE, [c]))[16:]}")

print("\n=== Двухбайтовые: проверка паттернов 11..19 + 01/00 ===")
# GATT-кадры из доков: {cmd, 00} и {cmd-10, 01}; проверим как 2.4G payload
for first, second in [(0x11, 0x01), (0x12, 0x01), (0x01, 0x00), (0x11, 0x00), (0x20, 0x00)]:
    print(f"[{first:02X} {second:02X}] -> {hx(encode(WBMSE, [first, second]))[16:]}")
