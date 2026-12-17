/// Проверенные таблицы команд протокола LoveSpouse (2.4G BLE broadcast).
///
/// Источник — декомпиляция официального приложения LoveSpouse 4.2.6
/// (`com.weibuiot.lib_device.ble.BleCommandUtil`), сверено с HCI-логами
/// mcontrol и OpenSpouse.
///
/// Ключевые факты из декомпиля:
/// - Company ID в ManufacturerData — **255 (0xFF)**, не 0xFFF0.
/// - Префикс по умолчанию — ASCII `wbMSE` = `77 62 4D 53 45`
///   (используется, если у устройства нет своего `BroadcastPrefix`).
/// - Payload — ОДИН байт: `00` стоп, `11`..`19` режимы 1..9, `20` «другое».
/// - Двухканальные: CH1 (толчки) = `30`..`39`, CH2 (вибрация) = `40`..`49`.
/// - Эфирные 11 байт собирает `RfPayloadEncoder` (преамбула + CRC16 +
///   два прохода LFSR-whitening, адрес в обратном порядке).
library;

import '../ble/rf_payload_encoder.dart';
import '../models/device_profile.dart';

/// Байты сырых команд протокола.
abstract final class CommandBytes {
  /// Стоп — общий для всех каналов.
  static const int stop = 0x00;

  /// «Другое» (custom) — из `BleCommandUtil.i()`.
  static const int other = 0x20;

  /// Режимы 1..9: байт = 0x10 + N.
  static int mode(int n) => 0x10 + n;

  /// CH1 (толчки): байт = 0x30 + индекс.
  static int stroke(int index) => 0x30 + index;

  /// CH2 (вибрация): байт = 0x40 + индекс.
  static int vibe(int index) => 0x40 + index;
}

/// Семейство устройств: эфирный префикс + проверенные каналы.
class DeviceFamily {
  const DeviceFamily({
    required this.id,
    required this.name,
    required this.prefixHex,
    required this.channels,
    this.manufacturerId = KnownDevices.companyId,
    this.note,
  });

  final String id;
  final String name;
  final String prefixHex;
  final int manufacturerId;
  final List<DeviceChannel> channels;
  final String? note;
}

abstract final class KnownDevices {
  /// Company ID из декомпиля: `addManufacturerData(255, payload)`.
  static const int companyId = 0xFF;

  /// Сырой префикс по умолчанию (ASCII "wbMSE") — `77 62 4d 53 45`.
  static const List<int> rawWbMse = <int>[0x77, 0x62, 0x4D, 0x53, 0x45];

  /// Эфирная команда для сырого префикса и байта команды.
  static String airCommand(List<int> rawPrefix, int commandByte) {
    final bytes = RfPayloadEncoder.encodeCommand(rawPrefix, commandByte);
    return bytes
        .sublist(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join();
  }

  /// Эфирный 8-байтовый префикс из сырого.
  static String airPrefix(List<int> rawPrefix) =>
      RfPayloadEncoder.airPrefixHex(rawPrefix);

  /// Ступени общего канала: стоп + режимы 1..9 (`00`, `11`..`19`).
  static List<String> stepsFor(List<int> rawPrefix) => <String>[
    airCommand(rawPrefix, CommandBytes.stop),
    for (var n = 1; n <= 9; n++) airCommand(rawPrefix, CommandBytes.mode(n)),
  ];

  /// Ступени CH1 (толчки): `30`..`39`.
  static List<String> strokeStepsFor(List<int> rawPrefix) => <String>[
    for (var i = 0; i <= 9; i++) airCommand(rawPrefix, CommandBytes.stroke(i)),
  ];

  /// Ступени CH2 (вибрация): `40`..`49`.
  static List<String> vibeStepsFor(List<int> rawPrefix) => <String>[
    for (var i = 0; i <= 9; i++) airCommand(rawPrefix, CommandBytes.vibe(i)),
  ];

  // Удобные геттеры для эталонного префикса wbMSE.
  static List<String> get allSteps => stepsFor(rawWbMse);
  static List<String> get strokeSteps => strokeStepsFor(rawWbMse);
  static List<String> get vibeSteps => vibeStepsFor(rawWbMse);

  static List<PresetCommand> _presets(List<String> steps) => <PresetCommand>[
    for (var i = 1; i < steps.length; i++)
      PresetCommand(
        id: 'p$i',
        label: 'Режим $i',
        cmdHex: steps[i],
        icon: 'speed_$i',
      ),
  ];

  // DeviceNormalViewModel.group: the remote selects firmware programs.
  // Continuous modes use the independent power table.
  static DeviceChannel remoteChannel(List<int> raw, {int bank = 0}) {
    final programs = [for (var i = 0; i <= 9; i++) airCommand(raw, bank + i)];
    return DeviceChannel(
      id: bank == 0
          ? 'ch_1'
          : bank == 0x30
          ? 'ch_stroke'
          : 'ch_vibe',
      name: bank == 0
          ? 'Пульт'
          : bank == 0x30
          ? 'Канал 1'
          : 'Канал 2',
      type: ChannelType.vibrate,
      stopCmdHex: programs.first,
      intensityStepsHex: bank == 0 ? stepsFor(raw) : programs.take(4).toList(),
      presets: [
        for (var i = 1; i <= 9; i++)
          PresetCommand(
            id: 'remote_$i',
            label: i <= 3 ? 'Скорость $i' : 'Режим $i',
            cmdHex: programs[i],
            icon: i <= 3 ? 'speed_$i' : 'pattern_$i',
          ),
      ],
    );
  }

  static List<DeviceChannel> importedChannels(List<int> raw, Object? classic) {
    if (classic is List && classic.length == 1 && classic.first is Map) {
      final id = int.tryParse((classic.first as Map)['Id'].toString());
      if (id == 1 || id == 11) return [remoteChannel(raw)];
      if (id == 3 || id == 6 || id == 16) {
        return [remoteChannel(raw, bank: 0x30), remoteChannel(raw, bank: 0x40)];
      }
    }
    return channelsFromRawPrefix(raw);
  }

  /// Каналы из сырого префикса API — рассчитываются на лету (Fastcon).
  static List<DeviceChannel> channelsFromRawPrefix(List<int> raw) {
    final steps = stepsFor(raw);
    return <DeviceChannel>[
      DeviceChannel(
        id: 'ch_1',
        name: 'Мотор 1',
        type: ChannelType.vibrate,
        stopCmdHex: steps.first,
        intensityStepsHex: steps,
        presets: _presets(steps),
      ),
    ];
  }

  /// Двухканальное устройство: независимые каналы «Толчки» и «Вибрация».
  static DeviceFamily dualMotor() {
    final stroke = strokeStepsFor(rawWbMse);
    final vibe = vibeStepsFor(rawWbMse);
    return DeviceFamily(
      id: 'dual-6db6',
      name: 'Два мотора (толчки + вибрация)',
      prefixHex: airPrefix(rawWbMse),
      note: 'Каналы независимы: CH1 = 0x30..0x39, CH2 = 0x40..0x49.',
      channels: <DeviceChannel>[
        DeviceChannel(
          id: 'ch_stroke',
          name: 'Толчки',
          type: ChannelType.vibrate,
          stopCmdHex: stroke.first,
          intensityStepsHex: stroke,
          presets: _presets(stroke),
        ),
        DeviceChannel(
          id: 'ch_vibe',
          name: 'Вибрация',
          type: ChannelType.vibrate,
          stopCmdHex: vibe.first,
          intensityStepsHex: vibe,
          presets: _presets(vibe),
        ),
      ],
    );
  }

  /// Одноканальное устройство (общий канал, 9 режимов).
  static DeviceFamily singleMotor() => DeviceFamily(
    id: 'single-6db6',
    name: 'Один мотор (9 режимов)',
    prefixHex: airPrefix(rawWbMse),
    note: 'Режимы 1..9 = байты 0x11..0x19 (декомпиль 4.2.6).',
    channels: channelsFromRawPrefix(rawWbMse),
  );

  /// Все известные семейства для оффлайн-базы.
  static List<DeviceFamily> all() => <DeviceFamily>[singleMotor(), dualMotor()];

  /// Находит семейство по эфирному префиксу.
  static DeviceFamily? byPrefix(String prefixHex) {
    final normalized = prefixHex
        .replaceAll(RegExp('[^0-9a-fA-F]'), '')
        .toUpperCase();
    for (final family in all()) {
      if (family.prefixHex == normalized) return family;
    }
    return null;
  }
}
