import 'package:material_ui/material_ui.dart';

import '../../core/data/builtin_devices.dart';
import '../../core/models/device_profile.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/noctwave_sheet.dart';

/// Страница «Другие варианты» добавления устройства: выбор из встроенной
/// оффлайн-базы пресетов и ручное создание профиля (ТЗ 3.2.2.2–3).
class AddDevicePage extends StatefulWidget {
  const AddDevicePage({super.key, required this.store});

  final LocalStore store;

  @override
  State<AddDevicePage> createState() => _AddDevicePageState();
}

class _AddDevicePageState extends State<AddDevicePage> {
  late final _catalog = BuiltinDevices.load();
  final _nameController = TextEditingController();
  final _prefixController = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _prefixController.dispose();
    super.dispose();
  }

  Future<void> _saveProfile(DeviceProfile profile) async {
    if (_saving) return;
    _saving = true;
    try {
      await widget.store.saveDevices(widget.store.loadDevices()..add(profile));
      if (mounted && ModalRoute.of(context)!.isCurrent) {
        Navigator.pop(context, profile);
      }
    } catch (_) {
      _saving = false;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось сохранить профиль. Попробуй ещё раз.'),
        ),
      );
    }
  }

  Future<void> _createManual() async {
    final prefix = _prefixController.text.trim();
    if (prefix.length != 16 || !RegExp(r'^[0-9a-fA-F]{16}$').hasMatch(prefix)) {
      setState(() => _error = 'Введи 16 символов от 0 до 9 и от A до F');
      return;
    }
    final profile = DeviceProfile(
      id: 'manual-${DateTime.now().millisecondsSinceEpoch}',
      name: _nameController.text.trim().isEmpty
          ? 'Моё устройство'
          : _nameController.text.trim(),
      broadcastPrefixHex: prefix.toUpperCase(),
      manufacturerId: 0xFF,
      channels: <DeviceChannel>[
        const DeviceChannel(
          id: 'ch_1',
          name: 'Канал 1',
          type: ChannelType.generic,
          stopCmdHex: 'E5157D',
          intensityStepsHex: <String>['E5157D'],
        ),
      ],
      createdAt: DateTime.now().toUtc(),
    );
    await _saveProfile(profile);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Выбрать вручную')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: <Widget>[
          Text(
            'Готовые профили',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Нажми на подходящий профиль, чтобы добавить его без интернета.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          FutureBuilder<BuiltinDevices>(
            future: _catalog,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                  'Не удалось открыть каталог. Можно создать свой профиль ниже.',
                  style: TextStyle(color: scheme.error),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return Column(
                children: <Widget>[
                  for (final template in snapshot.data!.profiles)
                    WaveAction(
                      icon: switch (template.id) {
                        'builtin-dual' => Icons.waves_rounded,
                        'builtin-manual' => Icons.tune_rounded,
                        _ => Icons.graphic_eq_rounded,
                      },
                      highlight: template.channels.length > 1,
                      title: template.name,
                      subtitle: template.broadcastPrefixHex,
                      trailing: Icon(
                        Icons.add_rounded,
                        color: scheme.onPrimaryContainer,
                      ),
                      onTap: () =>
                          _saveProfile(BuiltinDevices.instantiate(template)),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),
          Text('Свой профиль', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Если известен префикс устройства, можно задать его самостоятельно.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Название устройства',
              prefixIcon: Icon(Icons.edit_outlined),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _prefixController,
            autocorrect: false,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: 'Префикс HEX',
              helperText: '16 символов · 8 байт',
              prefixIcon: const Icon(Icons.tag_rounded),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            onPressed: _createManual,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Создать пустой профиль'),
          ),
        ],
      ),
    );
  }
}
