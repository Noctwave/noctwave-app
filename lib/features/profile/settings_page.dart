import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/ble/tx_log.dart';
import '../../core/models/device_profile.dart';
import '../../core/security/app_lock.dart';
import '../../core/storage/local_store.dart';
import '../../core/storage/settings_controller.dart';
import '../../core/theme/noctwave_sheet.dart';
import '../debug/debug_page.dart';
import 'ai_settings.dart';
import 'color_picker_dialog.dart';

enum _Section {
  appearance('Оформление'),
  controls('Пульт и СТОП'),
  privacy('Вход и защита'),
  backup('Резервные копии'),
  developer('Разработчик');

  const _Section(this.title);
  final String title;
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final SettingsController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget link(IconData icon, String title, String subtitle, Widget page) =>
        ListTile(
          minTileHeight: 76,
          leading: CircleAvatar(
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
            child: Icon(icon, size: 21),
          ),
          title: Text(title),
          subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => page),
          ),
        );
    Widget section(_Section item, IconData icon, String subtitle) =>
        link(icon, item.title, subtitle, _SettingsSection(item, controller));

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Настройки')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            _group([
              section(
                _Section.appearance,
                Icons.palette_outlined,
                'Тема, цвет и пульсация',
              ),
              section(
                _Section.controls,
                Icons.tune_rounded,
                'Отклик, таймер и кнопка «−»',
              ),
              link(
                Icons.auto_awesome_rounded,
                'Подключение ИИ',
                'Провайдер и модель',
                const AiSettings(),
              ),
            ]),
            _group([
              section(
                _Section.privacy,
                Icons.lock_outline_rounded,
                'PIN и биометрия',
              ),
              section(
                _Section.backup,
                Icons.folder_outlined,
                'Устройства и ритмы',
              ),
            ]),
            if (controller.settings.debugModeEnabled)
              _group([
                section(
                  _Section.developer,
                  Icons.bug_report_outlined,
                  'Диагностика BLE',
                ),
              ]),
          ],
        ),
      ),
    );
  }

  Widget _group(List<Widget> items) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (index, item) in items.indexed) ...[
          if (index > 0) const Divider(height: 1, indent: 72, endIndent: 16),
          item,
        ],
      ],
    ),
  );
}

class _SettingsSection extends StatefulWidget {
  const _SettingsSection(this.section, this.controller);
  final _Section section;
  final SettingsController controller;

  @override
  State<_SettingsSection> createState() => _SettingsSectionState();
}

class _SettingsSectionState extends State<_SettingsSection> {
  late final TxLog _txLog = TxLog();
  late final AppLock _lock = AppLock();

  AppSettings get _settings => widget.controller.settings;
  LocalStore get _store => widget.controller.store;

  Future<void> _update(AppSettings next) => widget.controller.update(next);

  // ── Тема ────────────────────────────────────────────────────────────

  Widget _themeSelector() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final vertical = MediaQuery.textScalerOf(context).scale(14) > 17;
    Widget option(String key, String title, IconData icon) {
      final selected = key == _settings.themeMode;
      final button = Semantics(
        selected: selected,
        child: OutlinedButton(
          onPressed: () =>
              unawaited(_update(_settings.copyWith(themeMode: key))),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 12),
            backgroundColor: selected
                ? colors.primaryContainer
                : colors.surface,
            foregroundColor: selected
                ? colors.onPrimaryContainer
                : colors.onSurfaceVariant,
            side: BorderSide(
              color: selected ? colors.primary : colors.outlineVariant,
            ),
          ),
          child: Flex(
            mainAxisSize: MainAxisSize.min,
            direction: vertical ? Axis.horizontal : Axis.vertical,
            spacing: 6,
            children: [
              Icon(icon, size: 22),
              Text(title, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
      return vertical ? button : Expanded(child: button);
    }

    return Flex(
      direction: vertical ? Axis.vertical : Axis.horizontal,
      crossAxisAlignment: vertical
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.center,
      spacing: 6,
      mainAxisSize: MainAxisSize.min,
      children: [
        option('system', 'Система', Icons.contrast_rounded),
        option('dark', 'Тёмная', Icons.dark_mode_outlined),
        option('light', 'Светлая', Icons.light_mode_outlined),
      ],
    );
  }

  // ── Акцентный цвет ──────────────────────────────────────────────────

  static const List<(String, int)> _accentPresets = <(String, int)>[
    ('Индиго', 0xFF6366F1),
    ('Фиолет', 0xFF8B5CF6),
    ('Бирюза', 0xFF14B8A6),
    ('Роза', 0xFFF43F5E),
    ('Янтарь', 0xFFF59E0B),
    ('Лайм', 0xFF84CC16),
  ];

  Widget _accentPicker() {
    final isCustom = !_accentPresets.any(
      (p) => p.$2 == _settings.accentColorValue,
    );
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Акцентный цвет',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            _AccentDot(
              color: isCustom
                  ? Color(_settings.accentColorValue)
                  : Theme.of(context).colorScheme.primaryContainer,
              label: 'Свой цвет',
              selected: isCustom,
              icon: Icons.colorize,
              onTap: () => unawaited(_pickCustomColor()),
            ),
          ],
        ),
        Row(
          children: [
            for (final (name, value) in _accentPresets)
              Expanded(
                child: Center(
                  child: _AccentDot(
                    color: Color(value),
                    label: name,
                    selected: _settings.accentColorValue == value,
                    onTap: () => unawaited(
                      _update(_settings.copyWith(accentColorValue: value)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickCustomColor() async {
    final picked = await showColorPicker(
      context,
      Color(_settings.accentColorValue),
    );
    if (picked == null) return;
    await _update(_settings.copyWith(accentColorValue: picked.toARGB32()));
  }

  // ── PIN / биометрия ─────────────────────────────────────────────────

  Future<void> _setPin() async {
    final pin = await _newPin();
    if (pin == null) return;
    await _update(_settings.copyWith(appPinHash: AppLock.hashPin(pin)));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('PIN установлен')));
  }

  Future<void> _removePin() async {
    await _update(
      _settings.copyWith(clearPinHash: true, biometricUnlock: false),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Блокировка отключена')));
  }

  Future<void> _toggleBiometric(bool enable) async {
    if (!enable) {
      await _update(_settings.copyWith(biometricUnlock: false));
      return;
    }
    final available = await _lock.isBiometricAvailable();
    if (!available) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Биометрия недоступна на этом устройстве'),
        ),
      );
      return;
    }
    final ok = await _lock.authenticateBiometric();
    if (!ok) return;
    await _update(_settings.copyWith(biometricUnlock: true));
  }

  Future<String?> _newPin() {
    final form = GlobalKey<FormState>();
    var pin = '';
    return showNoctwaveSheet<String>(
      context,
      title: 'Новый PIN',
      subtitle: 'Придумай код из 4–6 цифр для входа в приложение.',
      builder: (ctx) => Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextFormField(
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              obscureText: true,
              maxLength: 6,
              decoration: const InputDecoration(
                labelText: 'PIN',
                errorMaxLines: 2,
              ),
              onChanged: (value) => pin = value,
              validator: (_) => RegExp(r'^[0-9]{4,6}$').hasMatch(pin)
                  ? null
                  : 'Введи от 4 до 6 цифр',
            ),
            const SizedBox(height: 8),
            TextFormField(
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 6,
              decoration: const InputDecoration(
                labelText: 'Повтори PIN',
                errorMaxLines: 2,
              ),
              validator: (value) => value == pin ? null : 'Коды не совпадают',
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(ctx, pin);
              },
              child: const Text('Сохранить'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
          ],
        ),
      ),
    );
  }

  // ── Экспорт / импорт ────────────────────────────────────────────────

  Future<void> _exportBackup() async {
    try {
      final backup = _store.exportBackup();
      final dir = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().toIso8601String().split('T').first;
      final file = File('${dir.path}/noctwave-backup-$stamp.json');
      await file.writeAsString(backup.encode());
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path, mimeType: 'application/json')],
          subject: 'Noctwave backup $stamp',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось экспортировать базу')),
      );
    }
  }

  Future<void> _importBackup() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: <String>['json'],
    );
    if (files.isEmpty) return;
    try {
      final bytes = await files.first.readAsBytes();
      final backup = AppBackup.decode(String.fromCharCodes(bytes));
      await _store.importBackup(backup);
      widget.controller.reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Импортировано: ${backup.devices.length} устройств, '
            '${backup.patterns.length} ритмов',
          ),
        ),
      );
    } on FormatException {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Некорректный JSON')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: Text(widget.section.title)),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: <Widget>[
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: ListTileTheme.merge(
                iconColor: Theme.of(context).colorScheme.onSurfaceVariant,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(children: _controls()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _controls() => switch (widget.section) {
    _Section.appearance => [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _themeSelector(),
            const SizedBox(height: 10),
            _accentPicker(),
          ],
        ),
      ),
      const Divider(height: 1, indent: 16, endIndent: 16),
      SwitchListTile(
        title: const Text('Пульсация'),
        subtitle: const Text('Подсветка в такт интенсивности'),
        value: _settings.pulseAnimation,
        onChanged: (v) =>
            unawaited(_update(_settings.copyWith(pulseAnimation: v))),
      ),
    ],
    _Section.controls => [
      SwitchListTile(
        title: const Text('Тактильный отклик'),
        subtitle: const Text('При смене режима и нажатии СТОП'),
        value: _settings.hapticsEnabled,
        onChanged: (v) =>
            unawaited(_update(_settings.copyWith(hapticsEnabled: v))),
      ),
      SwitchListTile(
        title: const Text('Таймер Кегеля'),
        value: _settings.kegelModule,
        onChanged: (v) =>
            unawaited(_update(_settings.copyWith(kegelModule: v))),
      ),
      SwitchListTile(
        title: const Text('СТОП по кнопке «−»'),
        subtitle: const Text('Уменьшение громкости, даже под замком'),
        value: _settings.volumeDownStop,
        onChanged: (v) =>
            unawaited(_update(_settings.copyWith(volumeDownStop: v))),
      ),
      const ListTile(
        leading: Icon(Icons.shield_outlined),
        title: Text('При выходе пульт отправляет СТОП'),
      ),
    ],
    _Section.privacy => [
      ListTile(
        leading: const Icon(Icons.pin_outlined),
        title: Text(
          _settings.appPinHash == null ? 'Установить PIN' : 'Изменить PIN',
        ),
        onTap: () => unawaited(_setPin()),
      ),
      if (_settings.appPinHash != null)
        ListTile(
          leading: const Icon(Icons.lock_open_outlined),
          title: const Text('Отключить блокировку'),
          onTap: () => unawaited(_removePin()),
        ),
      SwitchListTile(
        title: const Text('Биометрия'),
        subtitle: const Text('Вход по лицу или отпечатку'),
        value: _settings.biometricUnlock,
        onChanged: (v) => unawaited(_toggleBiometric(v)),
      ),
    ],
    _Section.backup => [
      ListTile(
        leading: const Icon(Icons.ios_share_outlined),
        title: const Text('Экспорт базы в JSON'),
        subtitle: const Text('Сохранить или поделиться'),
        onTap: () => unawaited(_exportBackup()),
      ),
      ListTile(
        leading: const Icon(Icons.file_open_outlined),
        title: const Text('Импорт базы из JSON'),
        subtitle: const Text('Заменит текущие устройства и ритмы'),
        onTap: () => unawaited(_importBackup()),
      ),
    ],
    _Section.developer => [
      SwitchListTile(
        title: const Text('Режим разработчика'),
        subtitle: const Text(
          'HEX-инжектор · инспектор пакетов · тюнинг движка',
        ),
        value: _settings.debugModeEnabled,
        onChanged: (v) {
          unawaited(_update(_settings.copyWith(debugModeEnabled: v)));
          if (!v) Navigator.pop(context);
        },
      ),
      ListTile(
        leading: Icon(
          Icons.bug_report_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: const Text('Открыть Debug Mode'),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DebugPage(store: _store, txLog: _txLog),
            ),
          );
        },
      ),
    ],
  };
}

class _AccentDot extends StatelessWidget {
  const _AccentDot({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: IconButton(
        tooltip: label,
        onPressed: onTap,
        style: IconButton.styleFrom(
          foregroundColor: color.computeLuminance() > .179
              ? Colors.black
              : Colors.white,
          backgroundColor: color,
          minimumSize: const Size.square(36),
          padding: EdgeInsets.zero,
          side: selected
              ? BorderSide(
                  width: 2,
                  color: Theme.of(context).colorScheme.onSurface,
                )
              : null,
        ),
        icon: Icon(icon ?? (selected ? Icons.check_rounded : null), size: 20),
      ),
    );
  }
}
