import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/storage/local_store.dart';
import '../../core/storage/settings_controller.dart';
import '../../core/theme/noctwave_sheet.dart';
import '../../core/theme/wave_art.dart';

import 'settings_page.dart';

/// Вкладка «Профиль» — личный профиль пользователя: имя, пол, возраст,
/// сводка по устройствам и ритмам. Настройки вынесены на подстраницу.
/// Пять нажатий на версию в «О программе» включают режим разработчика.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.controller, this.community});
  final Widget? community;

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
    final theme = Theme.of(context);
    showNoctwaveSheet<void>(
      context,
      title: 'О программе',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 88,
            child: WaveArt(color: theme.colorScheme.primary, heart: true),
          ),
          TextButton(
            onPressed: _onVersionTap,
            child: Text('Noctwave 1.0.0', style: theme.textTheme.titleLarge),
          ),
          const Text(
            'Пульт и личные записи работают без интернета. Сеть нужна для поиска модели, загрузки фото, ИИ-пилота и сообщества. В сообществе публичны выбранный ник и опубликованные ритмы.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () =>
                showLicensePage(context: ctx, applicationName: 'Noctwave'),
            icon: const Icon(Icons.article_outlined),
            label: const Text('Лицензии'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          toolbarHeight: 76,
          titleSpacing: 20,
          title: Text('Профиль', style: theme.textTheme.headlineMedium),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          children: <Widget>[
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: LinearGradient(
                  begin: Alignment.bottomLeft,
                  end: Alignment.topRight,
                  colors: [
                    scheme.surface,
                    scheme.primaryContainer,
                    Color.alphaBlend(
                      scheme.tertiary.withValues(alpha: .22),
                      scheme.surface,
                    ),
                  ],
                ),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    left: 48,
                    top: -4,
                    child: Align(
                      alignment: Alignment.topRight,
                      child: SizedBox(
                        height: 124,
                        width: double.infinity,
                        child: WaveArt(color: scheme.primary),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _Monogram(_settings.profileName),
                            const Spacer(),
                            IconButton.filled(
                              style: IconButton.styleFrom(
                                backgroundColor: scheme.surface,
                                foregroundColor: scheme.onSurface,
                              ),
                              tooltip: 'Редактировать профиль',
                              onPressed: _editProfile,
                              icon: const Icon(Icons.edit_outlined, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text(
                          _settings.profileName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_settings.profileGender} · ${_settings.profileAge} ${_years(_settings.profileAge)}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Divider(
                          height: 1,
                          color: scheme.onSurface.withValues(alpha: .12),
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 24,
                          runSpacing: 12,
                          children: [
                            _stat(
                              Icons.devices_rounded,
                              'Устройства',
                              widget.controller.store.loadDevices().length,
                            ),
                            _stat(
                              Icons.graphic_eq_rounded,
                              'Ритмы',
                              widget.controller.store.loadPatterns().length,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  if (widget.community != null) widget.community!,
                  ListTile(
                    minTileHeight: 72,
                    leading: CircleAvatar(
                      backgroundColor: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                      child: const Icon(Icons.tune_rounded, size: 21),
                    ),
                    title: const Text('Настройки'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            SettingsPage(controller: widget.controller),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 72, endIndent: 16),
                  ListTile(
                    minTileHeight: 72,
                    leading: CircleAvatar(
                      backgroundColor: scheme.tertiary.withValues(alpha: .12),
                      foregroundColor: scheme.tertiary,
                      child: const Icon(Icons.info_outline_rounded, size: 21),
                    ),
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

  Widget _stat(IconData icon, String label, int count) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Flexible(child: Text(label, style: theme.textTheme.bodyMedium)),
        const SizedBox(width: 8),
        Text('$count', style: theme.textTheme.titleMedium),
      ],
    );
  }
}

class _Monogram extends StatelessWidget {
  const _Monogram(this.name);
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: scheme.surface,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.primary.withValues(alpha: .5)),
        ),
        child: CircleAvatar(
          radius: 32,
          backgroundColor: scheme.primary,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              name.trim().characters.firstOrNull?.toUpperCase() ?? '♪',
              style: theme.textTheme.headlineMedium?.copyWith(
                color: scheme.onPrimary,
              ),
            ),
          ),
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
    appBar: AppBar(title: const Text('Мой профиль')),
    body: SafeArea(
      child: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Center(child: _Monogram(name)),
            const SizedBox(height: 12),
            Text(
              'Профиль хранится на этом устройстве',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            TextFormField(
              initialValue: name,
              maxLength: 40,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Ник',
                prefixIcon: Icon(Icons.person_outline),
              ),
              onChanged: (v) => setState(() => name = v),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Введите имя' : null,
            ),
            const SizedBox(height: 12),
            Text('Пол', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              direction: MediaQuery.textScalerOf(context).scale(14) > 20
                  ? Axis.vertical
                  : Axis.horizontal,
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
