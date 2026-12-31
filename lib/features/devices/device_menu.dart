import 'package:material_ui/material_ui.dart';

import '../../core/theme/noctwave_sheet.dart';
import '../../core/theme/noctwave_theme.dart';

Future<void> showDeviceMenu(
  BuildContext context, {
  required String name,
  required Future<void> Function() rename,
  required Future<void> Function() duplicate,
  required Future<void> Function() delete,
  Future<void> Function()? editModes,
  Future<void> Function()? copyChannels,
}) async {
  final action = await showNoctwaveSheet<Future<void> Function()>(
    context,
    title: name,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (editModes != null)
          WaveAction(
            icon: Icons.tune_rounded,
            title: 'Настроить режимы',
            highlight: true,
            onTap: () => Navigator.pop(ctx, editModes),
          ),
        if (copyChannels != null)
          WaveAction(
            icon: Icons.graphic_eq_rounded,
            title: 'Схема команд',
            subtitle: 'Проверить каналы на отдельной копии',
            onTap: () => Navigator.pop(ctx, copyChannels),
          ),
        WaveAction(
          icon: Icons.drive_file_rename_outline_rounded,
          title: 'Переименовать',
          onTap: () => Navigator.pop(ctx, rename),
        ),
        WaveAction(
          icon: Icons.copy_rounded,
          title: 'Дублировать',
          onTap: () => Navigator.pop(ctx, duplicate),
        ),
        WaveAction(
          icon: Icons.delete_outline_rounded,
          title: editModes == null ? 'Удалить' : 'Удалить устройство',
          destructive: true,
          onTap: () => Navigator.pop(ctx, delete),
        ),
      ],
    ),
  );
  if (context.mounted && action != null) await action();
}

Future<bool> confirmDeviceDeletion(BuildContext context, String name) async {
  return await showNoctwaveSheet<bool>(
        context,
        title: 'Удалить «$name»?',
        subtitle: 'Профиль исчезнет из списка устройств на этом телефоне.',
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: NoctwavePalette.stop,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Удалить'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
          ],
        ),
      ) ??
      false;
}
