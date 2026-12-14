import sys, json
sys.path.insert(0, r'E:\Projects Directory\noctwave-app\tools')
from verify_commands import encode, hx, WBMSE

def cmd(b):
    return hx(encode(WBMSE, [b]))[16:]

air_prefix = hx(encode(WBMSE, [0x00]))[:16]
print("air prefix:", air_prefix)

all_steps = [cmd(0x00)] + [cmd(0x10 + n) for n in range(1, 10)]
stroke = [cmd(0x30 + i) for i in range(10)]
vibe = [cmd(0x40 + i) for i in range(10)]

print("all:", all_steps)
print("stroke:", stroke)
print("vibe:", vibe)

def presets(steps):
    return [
        {"id": f"p{i}", "label": f"Режим {i}", "cmdHex": steps[i], "icon": f"speed_{i}", "isCustom": False}
        for i in range(1, len(steps))
    ]

doc = {
    "version": 3,
    "comment": (
        "Команды восстановлены из декомпиляции LoveSpouse 4.2.6 "
        "(BleCommandUtil). Payload: 00=стоп, 11..19=режимы 1..9, "
        "30..39=CH1(толчки), 40..49=CH2(вибрация). Company ID=255 (0xFF). "
        "Префикс wbMSE=77624D5345 -> эфирный 6DB643CE97FE427C."
    ),
    "devices": [
        {
            "id": "builtin-single-9",
            "name": "Один мотор (9 режимов)",
            "broadcastPrefixHex": air_prefix,
            "manufacturerId": 255,
            "channels": [{
                "id": "ch_all",
                "name": "Вибрация",
                "type": "vibrate",
                "stopCmdHex": all_steps[0],
                "intensityStepsHex": all_steps,
                "presets": presets(all_steps),
            }],
        },
        {
            "id": "builtin-dual",
            "name": "Два мотора (толчки + вибрация)",
            "broadcastPrefixHex": air_prefix,
            "manufacturerId": 255,
            "channels": [
                {
                    "id": "ch_stroke",
                    "name": "Толчки",
                    "type": "vibrate",
                    "stopCmdHex": stroke[0],
                    "intensityStepsHex": stroke,
                    "presets": presets(stroke),
                },
                {
                    "id": "ch_vibe",
                    "name": "Вибрация",
                    "type": "vibrate",
                    "stopCmdHex": vibe[0],
                    "intensityStepsHex": vibe,
                    "presets": presets(vibe),
                },
            ],
        },
        {
            "id": "builtin-manual",
            "name": "Пустой профиль (Command Hunter)",
            "broadcastPrefixHex": air_prefix,
            "manufacturerId": 255,
            "channels": [{
                "id": "ch_vibe",
                "name": "Канал 1",
                "type": "generic",
                "stopCmdHex": all_steps[0],
                "intensityStepsHex": [all_steps[0]],
                "presets": [],
            }],
        },
    ],
    "commandBanks": [
        {"name": "Режимы 1-9 (0x11-0x19)", "commands": all_steps},
        {"name": "Стоп + режимы", "commands": [all_steps[0]] + all_steps[1:]},
        {"name": "CH1 толчки (0x30-0x39)", "commands": stroke},
        {"name": "CH2 вибрация (0x40-0x49)", "commands": vibe},
    ],
}

out = r'E:\Projects Directory\noctwave-app\assets\builtin_devices.json'
with open(out, 'w', encoding='utf-8') as f:
    json.dump(doc, f, ensure_ascii=False, indent=2)
print("WROTE", out)
