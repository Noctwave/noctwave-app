import 'package:material_ui/material_ui.dart';

import '../../core/models/device_profile.dart';

const modeIcons = {
  'Пульт': Icons.grid_view_rounded,
  'Жест': Icons.gesture_rounded,
  'Ритмы': Icons.graphic_eq_rounded,
  'Автопилот': Icons.all_inclusive_rounded,
  'ИИ-пилот': Icons.auto_awesome_rounded,
  'Сенсоры': Icons.vibration_rounded,
  'Микрофон': Icons.mic_none_rounded,
  'Медиа': Icons.play_circle_outline_rounded,
  'Кегель': Icons.timer_outlined,
};

List<String> availableModes(bool kegel) =>
    modeIcons.keys.where((mode) => kegel || mode != 'Кегель').toList();

List<String> orderedModes(DeviceProfile device, bool kegel) {
  final modes = availableModes(kegel);
  return {...device.modeOrder.where(modes.contains), ...modes}.toList();
}

List<String> visibleModes(List<String> order, Set<String> hidden) {
  final visible = order.where((mode) => !hidden.contains(mode)).toList();
  return visible.isEmpty ? order : visible;
}
