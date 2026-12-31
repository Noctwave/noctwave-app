import 'package:material_ui/material_ui.dart';

import '../core/network/community_session.dart';
import '../core/theme/noctwave_sheet.dart';
import '../core/theme/wave_art.dart';

Future<String?> _nickname(BuildContext context, {String? nick, String? error}) {
  var name = nick ?? '';
  return showNoctwaveSheet<String>(
    context,
    title: nick == null ? 'Выбери ник' : 'Изменить ник',
    subtitle: error ?? 'Этот ник виден всем. Выбери новый, если хочешь сохранить анонимность. Личные настройки останутся на телефоне.',
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            autofocus: true,
            initialValue: name,
            maxLength: 24,
            autocorrect: false,
            decoration: const InputDecoration(
              prefixText: '@',
              labelText: 'Ник в сообществе',
              helperText: '3–24 символа · a–z, 0–9 и _',
            ),
            onChanged: (v) => update(() => name = v.trim()),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: RegExp(r'^[A-Za-z0-9_]{3,24}$').hasMatch(name)
                ? () => Navigator.pop(ctx, name)
                : null,
            child: Text(nick == null ? 'Создать профиль' : 'Сохранить'),
          ),
        ],
      ),
    ),
  );
}

Future<void> manageCommunityAccount(
  BuildContext context,
  CommunitySession session,
) async {
  final nick = session.nick;
  final choice = await showNoctwaveSheet<String>(
    context,
    title: nick == null ? 'Сообщество' : '@$nick',
    subtitle: nick == null
        ? 'Смотреть и сохранять можно без аккаунта. Для публикаций, оценок и жалоб подтверди вход через Telegram.'
        : 'Профиль сообщества · Telegram подключён',
    builder: (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (nick == null) ...[
          SizedBox(
            height: 84,
            child: WaveArt(
              color: Theme.of(ctx).colorScheme.primary,
              heart: true,
            ),
          ),
          const Text(
            'Telegram может передать имя, ник и фото. Мы не сохраняем их. Для повторного входа хранится закрытая метка аккаунта. Публичный ник выбираешь ты.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, 'login'),
            icon: const Icon(Icons.send_rounded),
            label: const Text('Мне есть 18 · Войти через Telegram'),
          ),
        ] else ...[
          WaveAction(
            icon: Icons.graphic_eq_rounded,
            title: 'Мои публикации',
            subtitle: 'Посмотреть ритмы или снять с публикации',
            onTap: () => Navigator.pop(ctx, 'mine'),
          ),
          WaveAction(
            icon: Icons.edit_rounded,
            title: 'Изменить ник',
            onTap: () => Navigator.pop(ctx, 'rename'),
          ),
          WaveAction(
            icon: Icons.logout_rounded,
            title: 'Выйти на этом устройстве',
            onTap: () => Navigator.pop(ctx, 'logout'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'delete'),
            child: const Text('Удалить профиль сообщества'),
          ),
        ],
      ],
    ),
  );
  if (!context.mounted) return;
  switch (choice) {
    case 'login':
      await session.login(
        (error) async =>
            context.mounted ? await _nickname(context, error: error) : null,
      );
    case 'rename':
      final name = await _nickname(context, nick: nick);
      if (name != null) await session.rename(name);
    case 'logout':
      await session.signOut();
    case 'mine':
      final items = (await session.action('mine'))['items'] as List;
      if (!context.mounted) return;
      final item = await showNoctwaveSheet<Map>(
        context,
        title: 'Мои публикации',
        subtitle: items.isEmpty
            ? 'Здесь появятся твои ритмы после отправки.'
            : 'Последние 50 ритмов. Выбери ритм, чтобы снять его с публикации.',
        builder: (ctx) => Column(
          children: [
            for (final row in items)
              ListTile(
                title: Text(row['title']),
                leading: const Icon(Icons.graphic_eq_rounded),
                subtitle: Text(switch (row['status']) {
                  'published' => 'В ленте',
                  'pending' => 'На проверке',
                  _ => 'Скрыто',
                }),
                onTap: row['status'] == 'hidden'
                    ? null
                    : () => Navigator.pop(ctx, row),
              ),
          ],
        ),
      );
      if (item != null &&
          context.mounted &&
          await _confirm(
            context,
            'Снять «${item['title']}»?',
            'Снять с публикации',
          )) {
        await session.action('withdraw', {'id': item['id']});
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Ритм скрыт. Обнови ленту, чтобы увидеть изменения.',
              ),
            ),
          );
        }
      }
    case 'delete':
      if (await _confirm(
        context,
        'Удалить профиль, публикации и реакции навсегда?',
        'Подтвердить удаление через Telegram',
      )) {
        await session.signOut(delete: true);
      }
  }
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String action,
) async =>
    await showNoctwaveSheet<bool>(
      context,
      title: title,
      subtitle: 'Скачанные копии и личные записи останутся на телефонах.',
      builder: (ctx) => WaveAction(
        icon: Icons.delete_outline_rounded,
        title: action,
        destructive: true,
        onTap: () => Navigator.pop(ctx, true),
      ),
    ) ==
    true;
