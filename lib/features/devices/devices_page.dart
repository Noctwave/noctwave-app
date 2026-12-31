import 'package:material_ui/material_ui.dart';

import '../../core/models/device_profile.dart';
import '../../core/network/zlmicro_api.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/noctwave_sheet.dart';
import '../../core/theme/wave_art.dart';
import '../control/control_modes.dart';
import '../control/control_page.dart';
import 'code_qr_dialog.dart';
import 'device_avatar.dart';
import 'device_menu.dart';

class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  List<DeviceProfile> _devices = <DeviceProfile>[];
  bool _allModes = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    if (mounted) setState(() => _devices = widget.store.loadDevices());
  }

  Future<void> _showAddMenu() async {
    final added = await showAddDeviceSheet(context, widget.store);
    if (!mounted) return;
    _reload();
    if (added == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF92E2C3)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Добавлено · ${added.name}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
  }

  Future<void> _openDevice(DeviceProfile device, [String? mode]) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ControlPage(device: device, store: widget.store, initialMode: mode),
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _rename(DeviceProfile device) async {
    final name = await showNameSheet(
      context,
      title: 'Переименовать',
      initialValue: device.name,
    );
    if (!mounted || name == null) return;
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
    if (!await confirmDeviceDeletion(context, device.name) || !mounted) return;
    final devices = widget.store
        .loadDevices()
        .where((d) => d.id != device.id)
        .toList();
    await widget.store.saveDevices(devices);
    _reload();
  }

  Future<void> _showCardMenu(DeviceProfile device) => showDeviceMenu(
    context,
    name: device.name,
    rename: () => _rename(device),
    duplicate: () => _duplicate(device),
    delete: () => _delete(device),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        title: Text('Устройства', style: theme.textTheme.headlineMedium),
        actions: [
          if (_devices.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: IconButton.filled(
                tooltip: 'Добавить устройство',
                onPressed: _showAddMenu,
                style: IconButton.styleFrom(
                  backgroundColor: theme.colorScheme.onPrimaryContainer,
                  foregroundColor: theme.colorScheme.surface,
                ),
                icon: const Icon(Icons.add_rounded),
              ),
            ),
        ],
      ),
      body: switch (_devices.length) {
        0 => _buildEmptyState(),
        1 => _singleDevice(_devices.single),
        _ => GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: (MediaQuery.sizeOf(context).width / 190)
                .round()
                .clamp(2, 6),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
          ),
          itemCount: _devices.length,
          itemBuilder: (_, i) => _card(_devices[i], large: false),
        ),
      },
    );
  }

  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Column(
            children: [
              SizedBox(
                height: 200,
                width: double.infinity,
                child: WaveArt(color: theme.colorScheme.primary, heart: true),
              ),
              const SizedBox(height: 24),
              Text(
                'Поймай свой ритм',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 10, 32, 26),
                child: Text(
                  'Отсканируй QR-код, введи номер с коробки или выбери модель из списка.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: _showAddMenu,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Добавить устройство'),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _singleDevice(DeviceProfile device) {
    final theme = Theme.of(context);
    final modes = visibleModes(
      orderedModes(device, widget.store.loadSettings().kegelModule),
      device.hiddenModes.toSet(),
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 486),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: _card(device, large: true, mode: modes.first),
            ),
            if (modes.length > 1) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Быстрый доступ',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (modes.length > 5)
                    TextButton(
                      onPressed: () => setState(() => _allModes = !_allModes),
                      child: Text(_allModes ? 'Свернуть' : 'Все'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              LayoutBuilder(
                builder: (context, box) {
                  final narrow =
                      MediaQuery.textScalerOf(context).scale(14) > 18 ||
                      box.maxWidth < 270;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final (i, mode)
                          in modes
                              .skip(1)
                              .take(_allModes ? modes.length : 4)
                              .indexed)
                        SizedBox(
                          width: narrow
                              ? box.maxWidth
                              : (box.maxWidth - 10) / 2,
                          child: Material(
                            color: theme.colorScheme.surface,
                            borderRadius: BorderRadius.circular(20),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () => _openDevice(device, mode),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: box.maxWidth < 300 ? 9 : 14,
                                  vertical: 16,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      modeIcons[mode],
                                      size: 23,
                                      color: i == 0 || i == 3
                                          ? theme.colorScheme.tertiary
                                          : theme
                                                .colorScheme
                                                .onPrimaryContainer,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        mode,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _card(DeviceProfile device, {required bool large, String? mode}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bundled =
        device.barcode == '4923' ||
        (device.localImagePath ?? '').contains('20230608134458286.png');
    final names = device.activeChannels.map((ch) => ch.name).join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(.1, -.28),
            radius: .78,
            colors: [scheme.primaryContainer, scheme.surface],
          ),
        ),
        child: InkWell(
          onTap: () => _openDevice(device),
          onLongPress: () => _showCardMenu(device),
          child: Stack(
            children: [
              Positioned.fill(
                top: large ? 16 : 8,
                bottom: large ? 48 : 36,
                child: WaveArt(color: scheme.primary),
              ),
              Positioned.fill(
                top: large ? 6 : 0,
                bottom: large ? 60 : 46,
                child: Center(
                  child: FractionallySizedBox(
                    widthFactor: large ? .47 : .4,
                    heightFactor: large ? .64 : .68,
                    child: bundled
                        ? Image.asset(
                            'assets/4923.png',
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.high,
                          )
                        : DeviceAvatar(
                            url:
                                ZlmicroApi.productImageUrl(
                                  device.localImagePath,
                                ) ??
                                '',
                          ),
                  ),
                ),
              ),
              if (mode != null)
                Positioned(
                  left: 18,
                  top: 17,
                  right: 68,
                  child: Row(
                    children: [
                      Icon(
                        modeIcons[mode],
                        color: scheme.onPrimaryContainer,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          mode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Positioned(
                top: large ? 8 : 0,
                right: large ? 8 : 0,
                child: IconButton(
                  tooltip: 'Меню устройства',
                  onPressed: () => _showCardMenu(device),
                  icon: const Icon(Icons.more_horiz_rounded),
                ),
              ),
              Positioned(
                bottom: large ? 20 : 10,
                left: large ? 20 : 12,
                right: large ? 20 : 12,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            device.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: large
                                ? theme.textTheme.headlineSmall
                                : theme.textTheme.titleMedium,
                          ),
                          if (names.isNotEmpty)
                            Text(
                              names,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: large
                                  ? TextStyle(color: scheme.onSurfaceVariant)
                                  : theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    if (large)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: scheme.onPrimaryContainer,
                        ),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          color: scheme.surface,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
