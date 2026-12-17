import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/storage/local_store.dart';
import '../../core/storage/settings_controller.dart';

import 'settings_page.dart';

/// Вкладка «Профиль» — личный профиль пользователя: имя, пол, возраст,
/// сводка по устройствам и ритмам. Настройки вынесены на подстраницу.
/// Пять нажатий на версию в «О программе» включают режим разработчика.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.controller});

  final SettingsController controller;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  int _versionTaps = 0;

  AppSettings get _settings => widget.controller.settings;

  Future<void> _update(AppSettings next) => widget.controller.update(next);

  void _onVersionTap() {
    setState(() => _versionTaps++);
    if (_versionTaps >= 5 && !_settings.debugModeEnabled) {
      unawaited(_update(_settings.copyWith(debugModeEnabled: true)));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Режим разработчика активирован')),
      );
    }
  }

  Future<void> _editProfile() async {
    final result = await Navigator.of(context).push<(String, String, int)>(
      MaterialPageRoute(builder: (_) => _ProfileEditor(initial: _settings)),
    );
    if (result == null || !mounted) return;
    await _update(
      _settings.copyWith(
        profileName: result.$1,
        profileGender: result.$2,
        profileAge: result.$3,
      ),
    );
  }

  void _about() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
          child: Column(
            children: [
              Icon(
                Icons.graphic_eq_rounded,
                size: 54,
                color: Theme.of(ctx).colorScheme.primary,
              ),
              GestureDetector(
                onTap: _onVersionTap,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'Noctwave 1.0.0',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
              ),
              const Text(
                'Управление по Bluetooth без аккаунта. Профили и ритмы хранятся на телефоне. Интернет нужен для поиска модели и загрузки фото.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () =>
                    showLicensePage(context: ctx, applicationName: 'Noctwave'),
                child: const Text('Лицензии'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Профиль')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    scheme.primary.withValues(alpha: .23),
                    scheme.tertiary.withValues(alpha: .08),
                  ],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 27,
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        child: Text(
                          _settings.profileName.characters.firstOrNull
                                  ?.toUpperCase() ??
                              '♪',
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(color: scheme.onPrimary),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _settings.profileName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text(
                              '${_settings.profileGender} · ${_settings.profileAge} ${_years(_settings.profileAge)}',
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Редактировать профиль',
                        onPressed: _editProfile,
                        icon: const Icon(Icons.edit_outlined),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 18,
                    runSpacing: 8,
                    children: [
                      Text(
                        'Устройства · ${widget.controller.store.loadDevices().length}',
                      ),
                      Text(
                        'Ритмы · ${widget.controller.store.loadPatterns().length}',
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.tune_rounded),
                    title: const Text('Настройки'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            SettingsPage(controller: widget.controller),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 54),
                  ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('О программе'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _about,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _years(int age) {
  if (age % 100 >= 11 && age % 100 <= 14) return 'лет';
  return switch (age % 10) {
    1 => 'год',
    2 || 3 || 4 => 'года',
    _ => 'лет',
  };
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({required this.initial});
  final AppSettings initial;
  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  final form = GlobalKey<FormState>();
  late String name = widget.initial.profileName;
  late String gender = widget.initial.profileGender;
  late int age = widget.initial.profileAge;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Редактировать профиль')),
    body: SafeArea(
      child: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Center(
              child: CircleAvatar(
                radius: 38,
                child: Text(
                  name.trim().characters.firstOrNull?.toUpperCase() ?? '♪',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
            ),
            const SizedBox(height: 28),
            TextFormField(
              initialValue: name,
              maxLength: 40,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Имя',
                prefixIcon: Icon(Icons.person_outline),
              ),
              onChanged: (v) => setState(() => name = v),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Введите имя' : null,
            ),
            const SizedBox(height: 12),
            const Text('Пол'),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'Мужской', label: Text('Мужской')),
                ButtonSegment(value: 'Женский', label: Text('Женский')),
              ],
              selected: {gender},
              onSelectionChanged: (v) => setState(() => gender = v.first),
            ),
            const SizedBox(height: 22),
            TextFormField(
              initialValue: age.toString(),
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Возраст',
                prefixIcon: Icon(Icons.cake_outlined),
              ),
              validator: (v) {
                final n = int.tryParse(v?.trim() ?? '');
                return n == null || n < 1 || n > 120
                    ? 'Введите возраст от 1 до 120'
                    : null;
              },
              onSaved: (v) => age = int.parse(v!.trim()),
            ),
            const SizedBox(height: 28),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                form.currentState!.save();
                Navigator.pop(context, (name.trim(), gender, age));
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    ),
  );
}
