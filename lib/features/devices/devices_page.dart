import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/device_profile.dart';
import '../../core/network/zlmicro_api.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/noctwave_theme.dart';
import '../control/control_page.dart';
import 'add_device_page.dart';
import 'code_qr_dialog.dart';
import 'device_avatar.dart';

/// Вкладка «Устройства» (ТЗ 3.2.1): сетка сохранённых профилей,
/// Empty State, добавление через [AddDevicePage], долгое нажатие —
/// меню карточки (переименовать, дублировать, удалить).
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  List<DeviceProfile> _devices = <DeviceProfile>[];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() => _devices = widget.store.loadDevices());
  }

  /// Меню выбора способа добавления: Код/QR (маленькое окно) или
  /// «Другие варианты» (оффлайн-база + ручной профиль).
  Future<void> _showAddMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: NoctwaveColors.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 12),
            ListTile(
              leading: Icon(
                Icons.qr_code_scanner,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text('Код / QR'),
              subtitle: const Text('Найти модель по коду с коробки'),
              onTap: () => Navigator.pop(sheetContext, 'code'),
            ),
            ListTile(
              leading: Icon(
                Icons.more_horiz,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text('Другие варианты'),
              subtitle: const Text('Оффлайн-база и ручной профиль'),
              onTap: () => Navigator.pop(sheetContext, 'other'),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'code') {
      await showCodeQrDialog(context, widget.store);
      _reload();
    } else if (choice == 'other') {
      await _openAddPage();
    }
  }

  Future<void> _openAddPage() async {
    await Navigator.of(context).push<DeviceProfile>(
      MaterialPageRoute<DeviceProfile>(
        builder: (_) => AddDevicePage(store: widget.store),
      ),
    );
    _reload();
  }

  Future<void> _openDevice(DeviceProfile device) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ControlPage(device: device, store: widget.store),
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _rename(DeviceProfile device) async {
    final controller = TextEditingController(text: device.name);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Переименовать'),
        content: TextField(controller: controller, autofocus: true),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final json = device.toJson()..['name'] = name;
    final devices = widget.store.loadDevices();
    final idx = devices.indexWhere((d) => d.id == device.id);
    if (idx < 0) return;
    devices[idx] = DeviceProfile.fromJson(json);
    await widget.store.saveDevices(devices);
    _reload();
  }

  Future<void> _duplicate(DeviceProfile device) async {
    final json = device.toJson()
      ..['id'] = 'copy-${device.id}-${DateTime.now().millisecondsSinceEpoch}'
      ..['name'] = '${device.name} (копия)';
    final devices = widget.store.loadDevices()
      ..add(DeviceProfile.fromJson(json));
    await widget.store.saveDevices(devices);
    _reload();
  }

  Future<void> _delete(DeviceProfile device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Удалить «${device.name}»?'),
        content: const Text(
          'Профиль и записанные ритмы устройства '
          'будут удалены локально.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: NoctwavePalette.stop,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final devices = widget.store
        .loadDevices()
        .where((d) => d.id != device.id)
        .toList();
    await widget.store.saveDevices(devices);
    _reload();
  }

  void _showCardMenu(DeviceProfile device) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: NoctwaveColors.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('Переименовать'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_rename(device));
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Дублировать'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_duplicate(device));
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline,
                color: NoctwavePalette.stop,
              ),
              title: const Text('Удалить'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_delete(device));
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Устройства'),
        actions: <Widget>[
          // Верхний плюсик с цветной круглой подложкой.
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: GestureDetector(
              onTap: () => unawaited(_showAddMenu()),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Theme.of(context).colorScheme.primary,
                ),
                child: const Icon(Icons.add, color: Colors.white, size: 22),
              ),
            ),
          ),
        ],
      ),
      body: _devices.isEmpty ? _buildEmptyState() : _buildGrid(),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Container(
              width: 136,
              height: 136,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    Theme.of(context).colorScheme.primary
                        .withValues(alpha: .25),
                    Theme.of(context).colorScheme.primary
                        .withValues(alpha: .03),
                  ],
                ),
              ),
              child: Icon(
                Icons.bluetooth_searching_rounded,
                size: 60,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Пока нет устройств',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              'Добавьте устройство по коду с коробки\nили выберите готовый профиль.',
              textAlign: TextAlign.center,
              style: TextStyle(color: NoctwaveColors.of(context).textSecondary),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => unawaited(_showAddMenu()),
              icon: const Icon(Icons.add),
              label: const Text('Добавить устройство'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGrid() {
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        mainAxisExtent: 212,
      ),
      itemCount: _devices.length,
      itemBuilder: (context, i) {
        final device = _devices[i];
        final accent = Theme.of(context).colorScheme.primary;
        return Card(
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  accent.withValues(alpha: .14),
                  accent.withValues(alpha: 0),
                  NoctwavePalette.accentHigh.withValues(alpha: .06),
                ],
              ),
            ),
            child: InkWell(
              onTap: () => _openDevice(device),
              onLongPress: () => _showCardMenu(device),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        DeviceAvatar(
                          url:
                              ZlmicroApi.productImageUrl(
                                device.localImagePath,
                              ) ??
                              '',
                        ),
                        // Большая зона тапа (44×44), без ripple-анимации.
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _showCardMenu(device),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(
                              child: Icon(
                                Icons.more_vert,
                                size: 22,
                                color: NoctwaveColors.of(context).textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      device.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: device.channels
                          .map(
                            (ch) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary
                                    .withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                ch.name,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: NoctwaveColors.of(context)
                                      .textSecondary,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
