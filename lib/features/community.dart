import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/network/community_api.dart';
import '../core/network/community_session.dart';
import '../core/storage/local_store.dart';
import '../core/models/community_rhythm.dart';
import '../core/theme/noctwave_sheet.dart';
import '../core/theme/wave_art.dart';

Future<String?> editCommunityAccount(BuildContext context, String? nick) {
  var name = nick ?? '';
  return showNoctwaveSheet<String>(
    context,
    title: nick == null ? 'Вход через Telegram' : 'Мой ник',
    subtitle: 'Демо без подключения к Telegram. Другие увидят только выбранный ник. Пол и возраст останутся на телефоне.',
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 90,
            child: WaveArt(
              color: Theme.of(ctx).colorScheme.primary,
              heart: true,
            ),
          ),
          TextFormField(
            initialValue: name,
            onChanged: (v) => update(() => name = v.trim()),
            decoration: const InputDecoration(
              labelText: 'Публичный ник',
              prefixText: '@',
              helperText: '3–24 символа · a–z, 0–9 и _',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: RegExp(r'^[A-Za-z0-9_]{3,24}$').hasMatch(name)
                ? () => Navigator.pop(ctx, name)
                : null,
            child: Text(nick == null ? 'Войти в демо' : 'Сохранить'),
          ),
          if (nick != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: const Text('Выйти'),
            ),
        ],
      ),
    ),
  );
}

typedef _Beat = ({
  String title,
  String author,
  String info,
  int likes,
  int seed,
  CommunityPost? post,
});
_Beat _fromPost(CommunityPost post) {
  final time = Duration(milliseconds: post.duration);
  return (
    title: post.title,
    author: post.nick,
    likes: post.likes,
    info:
        '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}',
    seed: post.author.hashCode,
    post: post,
  );
}

const _beats = <_Beat>[
  (
    title: 'Бархатная волна',
    author: 'moonlight',
    info: '03:24 · Плавный',
    likes: 128,
    seed: 1,
    post: null,
  ),
  (
    title: 'Пульс города',
    author: 'neon',
    info: '01:48 · Бодрый',
    likes: 94,
    seed: 2,
    post: null,
  ),
  (
    title: 'Тёплый дождь',
    author: 'moonlight',
    info: '04:12 · Мягкий',
    likes: 61,
    seed: 3,
    post: null,
  ),
  (
    title: 'Пятый элемент',
    author: 'orbit',
    info: '02:05 · Переменный',
    likes: 32,
    seed: 4,
    post: null,
  ),
];

class CommunityPage extends StatefulWidget {
  const CommunityPage({
    super.key,
    required this.nick,
    required this.account,
    this.guest,
    this.session,
    this.store,
  });
  final CommunitySession? session;
  final LocalStore? store;
  final CommunityApi? guest;
  final String? nick;
  final VoidCallback account;
  @override
  State<CommunityPage> createState() => _CommunityPageState();
}

class _CommunityPageState extends State<CommunityPage> {
  int tab = 0;
  bool search = false;
  String query = '';
  final saved = <int>{};
  final votes = <int, int>{};
  final reported = <int>{};
  bool get live => widget.guest != null;
  final downloads = <String, CommunityPost>{};
  final feed = <CommunityPost>[];
  bool loading = false, more = false, entered = false, reading = false;
  String? feedError, localError;
  final busy = <String>{};
  final ratings = <String, int>{};
  final totals = <String, ({int likes, int dislikes})>{};
  final ratingBusy = <String>{};
  int revision = 0;
  bool get social => widget.session != null;

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> readRatings(List<CommunityPost> posts) async {
    final session = widget.session;
    if (session == null || session.nick == null || posts.isEmpty) return;
    final generation = revision;
    try {
      for (var i = 0; i < posts.length; i += 20) {
        final ids = posts.skip(i).take(20).map((p) => p.id).toList();
        final result = await session.action('votes', {'ids': ids});
        if (!mounted || generation != revision) return;
        final current = result['votes'] as Map;
        setState(() {
          for (final id in ids) {
            if (!ratingBusy.contains(id)) ratings[id] = current[id] ?? 0;
          }
        });
      }
    } catch (e) {
      if (mounted && generation == revision) {
        message(CommunityError.describe(e));
      }
    }
  }

  Future<void> rate(CommunityPost post, int value) async {
    final session = widget.session!;
    if (session.nick == null) {
      widget.account();
      return;
    }
    if (!ratingBusy.add(post.id)) return;
    final generation = revision;
    setState(() {});
    try {
      final result = await session.action('vote', {
        'id': post.id,
        'value': ratings[post.id] == value ? 0 : value,
      });
      if (!mounted || generation != revision) return;
      ratings[post.id] = result['vote'];
      totals[post.id] = (
        likes: result['likes'] as int,
        dislikes: result['dislikes'] as int,
      );
    } catch (e) {
      message(CommunityError.describe(e));
    } finally {
      if (mounted) setState(() => ratingBusy.remove(post.id));
    }
  }

  Future<void> report(CommunityPost post) async {
    if (widget.nick == null) {
      widget.account();
      return;
    }
    final reason = await showNoctwaveSheet<String>(
      context,
      title: 'Причина жалобы',
      subtitle: post.title,
      builder: (ctx) => Column(
        children: [
          for (final e in const {
            'spam': 'Спам',
            'unsafe': 'Небезопасный ритм',
            'privacy': 'Личные данные',
            'abuse': 'Оскорбления',
            'other': 'Другое',
          }.entries)
            ListTile(
              title: Text(e.value),
              onTap: () => Navigator.pop(ctx, e.key),
            ),
        ],
      ),
    );
    if (reason == null || !mounted) return;
    try {
      await widget.session!.action('report', {'id': post.id, 'reason': reason});
      message('Жалоба отправлена на проверку.');
    } catch (e) {
      message(CommunityError.describe(e));
    }
  }

  @override
  void initState() {
    super.initState();
    if (live) loadSaved();
  }

  Future<void> loadSaved() async {
    setState(() {
      reading = true;
      localError = null;
    });
    try {
      final result = await widget.guest!.saved();
      if (!mounted) return;
      downloads
        ..clear()
        ..addEntries(result.posts.map((p) => MapEntry(p.id, p)));
      if (result.invalid > 0) {
        localError = 'Не удалось прочитать ритмов: ${result.invalid}';
      }
    } catch (_) {
      localError = 'Не удалось открыть библиотеку';
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  Future<void> loadFeed({bool next = false}) async {
    if (loading) return;
    setState(() {
      entered = true;
      loading = true;
      feedError = null;
    });
    try {
      final page = await widget.guest!.feed(next ? feed.last : null);
      if (!mounted) return;
      if (!next) {
        feed.clear();
        totals.clear();
      }
      final ids = feed.map((p) => p.id).toSet();
      final added = page.where((p) => ids.add(p.id)).toList();
      feed.addAll(added);
      more = page.length == 20 && added.isNotEmpty;
      await readRatings(added);
    } catch (_) {
      feedError = 'Лента недоступна. Сохранённые ритмы можно открыть без сети.';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  bool marked(_Beat b) => b.post == null
      ? saved.contains(b.seed)
      : downloads.containsKey(b.post!.id);
  bool pending(_Beat b) => reading || busy.contains(b.post?.id);

  Future<void> toggleDownload(CommunityPost post) async {
    if (reading || !busy.add(post.id)) return;
    setState(() {});
    final removing = downloads.containsKey(post.id);
    try {
      if (removing) {
        final confirmed = await showNoctwaveSheet<bool>(
          context,
          title: 'Удалить «${post.title}» с телефона?',
          subtitle:
              'Если автор снимет публикацию, скачать её снова не получится.',
          builder: (ctx) => FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить копию'),
          ),
        );
        if (!mounted || confirmed != true) return;
        await widget.guest!.remove(post);
        downloads.remove(post.id);
      } else {
        await widget.guest!.save(post);
        downloads[post.id] = post;
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              removing ? 'Не удалось удалить копию' : 'Не удалось сохранить ритм. Проверь сеть и доступность публикации.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy.remove(post.id));
    }
  }

  @override
  void didUpdateWidget(CommunityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nick != oldWidget.nick) {
      revision++;
      ratings.clear();
      if (widget.nick != null && entered) readRatings([...feed]);
    }
    if (widget.nick == null) {
      votes.clear();
      reported.clear();
    }
  }

  void vote(_Beat beat, int value) {
    if (widget.nick == null) {
      widget.account();
      return;
    }
    setState(() => votes[beat.seed] = votes[beat.seed] == value ? 0 : value);
  }

  void save(_Beat b) {
    if (b.post != null) {
      toggleDownload(b.post!);
    } else {
      setState(() {
        if (!saved.add(b.seed)) saved.remove(b.seed);
      });
    }
  }

  String channels(_Beat b) => b.post?.tracks == 2 ? '2 канала' : '1 канал';
  void details(_Beat b) {
    showNoctwaveSheet<void>(
      context,
      title: b.title,
      subtitle: '@${b.author}  ·  ${b.info}',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Bars(seed: b.seed, height: 104, preview: b.post?.preview),
          Text(
            live
                ? '${channels(b)} · Только просмотр. Скачанные ритмы доступны без сети и не входят в резервную копию.'
                : '1 канал · Только просмотр. Демо не управляет устройством.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: pending(b)
                ? null
                : () {
                    Navigator.pop(ctx);
                    save(b);
                  },
            icon: const Icon(Icons.bookmark_outline_rounded),
            label: Text(
              marked(b)
                  ? 'Убрать из сохранённых'
                  : live
                  ? 'Сохранить на телефон'
                  : 'Сохранить в демо',
            ),
          ),
          if (!live)
            TextButton(
              onPressed: reported.contains(b.seed)
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      if (widget.nick == null) {
                        widget.account();
                        return;
                      }
                      setState(() => reported.add(b.seed));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Демо · жалоба не отправляется'),
                        ),
                      );
                    },
              child: Text(
                reported.contains(b.seed) ? 'Отмечено в демо' : 'Пожаловаться',
              ),
            ),
          if (social &&
              b.post != null &&
              b.post!.author != widget.session!.author)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                report(b.post!);
              },
              child: const Text('Пожаловаться'),
            ),
        ],
      ),
    );
  }

  void author(_Beat b) {
    showNoctwaveSheet<void>(
      context,
      title: '@${b.author}',
      subtitle: live ? 'Ритмы в текущей подборке' : 'Ритмы автора',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in source.where(
            (e) =>
                live ? e.post!.author == b.post!.author : e.author == b.author,
          ))
            WaveAction(
              icon: Icons.graphic_eq_rounded,
              title: r.title,
              subtitle: r.info,
              onTap: () {
                Navigator.pop(ctx);
                details(r);
              },
            ),
        ],
      ),
    );
  }

  Future<void> shareRecording() async {
    final store = widget.store!;
    final records = store.loadPatterns();
    final devices = store.loadDevices();
    final selected = await showNoctwaveSheet<int>(
      context,
      title: 'Выбери запись',
      subtitle: records.isEmpty
          ? 'Запиши ритм в пульте через REC. Нажми СТОП перед завершением записи.'
          : 'Поддерживаются ступени 1–3 пульта и СТОП. Системные программы 4–9 не переносятся.',
      builder: (ctx) => Column(
        children: [
          for (final (i, p) in records.indexed)
            WaveAction(
              icon: Icons.graphic_eq_rounded,
              title: p.name,
              subtitle: '${(p.durationMs / 1000).toStringAsFixed(1)} с',
              onTap: () => Navigator.pop(ctx, i),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final recording = records[selected];
    final device = devices.where((d) => d.id == recording.deviceId).firstOrNull;
    if (device == null) {
      message('Профиль устройства не найден.');
      return;
    }
    try {
      final export = CommunityRhythm.exportRemote(device, recording);
      final rhythm = CommunityRhythm.decode(
        export.body,
        version: 1,
        durationMs: export.durationMs,
        tracks: export.tracks,
      );
      final bars = rhythm.preview();
      if (!bars.any((n) => n > 0)) {
        message('В записи нет активных шагов.');
        return;
      }
      var name = '';
      var sending = false;
      String? error;
      final requestId = const Uuid().v4();
      await showNoctwaveSheet<void>(
        context,
        title: 'Новый ритм',
        subtitle:
            '@${widget.nick} · ${(export.durationMs / 1000).toStringAsFixed(1)} с · ${export.tracks == 1 ? '1 канал' : '2 канала'}',
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Bars(seed: 1, height: 82, preview: bars),
              TextField(
                maxLength: 60,
                enabled: !sending,
                decoration: const InputDecoration(
                  labelText: 'Публичное название',
                  hintText: 'Без личных данных и контактов',
                ),
                onChanged: (v) => update(() => name = v.trim()),
              ),
              const Text(
                'После проверки ритм появится в ленте. Другие смогут скачать копию. Данные устройства и личное название записи не отправляются.',
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.send_rounded),
                label: Text(sending ? 'Отправка…' : 'Отправить на проверку'),
                onPressed: sending || name.isEmpty
                    ? null
                    : () async {
                        update(() {
                          sending = true;
                          error = null;
                        });
                        try {
                          await widget.session!.action('publish', {
                            'title': name,
                            'version': 1,
                            'duration_ms': export.durationMs,
                            'tracks': export.tracks,
                            'request_id': requestId,
                            'body': base64Encode(export.body),
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          message(
                            'Ритм на проверке. Статус в разделе «Мои публикации».',
                          );
                        } catch (e) {
                          if (ctx.mounted) {
                            update(() {
                              sending = false;
                              error = CommunityError.describe(e);
                            });
                          }
                        }
                      },
              ),
            ],
          ),
        ),
      );
    } on FormatException catch (e) {
      message(
        '${e.message}. Нужна запись на 1–600 с со ступенями 1–3 и остановкой в конце.',
      );
    }
  }

  void publish() {
    if (widget.nick == null) {
      widget.account();
      return;
    }
    if (live) {
      shareRecording();
      return;
    }
    showNoctwaveSheet<void>(
      context,
      title: 'Новый ритм',
      subtitle: 'Публикация от @${widget.nick} · демо',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const TextField(
            decoration: InputDecoration(
              labelText: 'Название',
              hintText: 'Как назвать ритм?',
            ),
          ),
          const _Bars(seed: 3, height: 86),
          const Text('Пример · 1 канал · 02:15'),
          const SizedBox(height: 12),
          const Text(
            'Другие смогут сохранить копию. Данные устройства и личные записи останутся на телефоне.',
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Закрыть предпросмотр'),
          ),
        ],
      ),
    );
  }

  Iterable<_Beat> get source => live
      ? (tab == 2 ? downloads.values : feed).map(_fromPost)
      : (tab == 1 ? _beats.reversed : _beats);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final list = source
        .where(
          (b) =>
              (tab != 2 || marked(b)) &&
              '${b.title} ${b.author} ${b.info}'.toLowerCase().contains(query),
        )
        .toList();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Сообщество', style: t.textTheme.headlineMedium),
                ),
                IconButton(
                  tooltip: 'Поиск',
                  onPressed: () => setState(() {
                    search = !search;
                    query = '';
                  }),
                  icon: Icon(search ? Icons.close : Icons.search_rounded),
                ),
                if (live && entered && tab != 2)
                  IconButton(
                    tooltip: 'Обновить ленту',
                    onPressed: loading ? null : loadFeed,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                if (!live || (social && entered))
                  IconButton.filledTonal(
                    tooltip: 'Опубликовать',
                    onPressed: publish,
                    icon: const Icon(Icons.add_rounded),
                  ),
              ],
            ),
            if (social)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: Icon(
                    widget.nick == null
                        ? Icons.send_rounded
                        : Icons.account_circle_outlined,
                    size: 18,
                  ),
                  onPressed: widget.account,
                  label: Text(
                    widget.nick == null
                        ? 'Войти через Telegram'
                        : '@${widget.nick} · Мои публикации',
                  ),
                ),
              )
            else
              Text(
                live
                    ? 'Гостевой доступ · только просмотр и сохранение'
                    : 'Демо · изменения до перезапуска',
                style: t.textTheme.bodySmall,
              ),
            if (search)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextField(
                  autofocus: true,
                  onChanged: (v) =>
                      setState(() => query = v.trim().toLowerCase()),
                  decoration: InputDecoration(
                    hintText: live
                        ? 'Поиск по загруженным ритмам'
                        : 'Ритм, автор или настроение',
                  ),
                ),
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, label) in [
                    (0, live ? 'Новое' : 'В топе'),
                    if (!live) (1, 'Новое'),
                    (2, 'Сохранённое'),
                  ])
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 12, 8, 12),
                      child: ChoiceChip(
                        showCheckmark: false,
                        label: Text(label),
                        selected: i == tab,
                        onSelected: (_) => setState(() => tab = i),
                      ),
                    ),
                ],
              ),
            ),
            if (live && tab != 2 && !entered) ...[
              SizedBox(
                height: 140,
                child: WaveArt(color: t.colorScheme.primary, heart: true),
              ),
              Text('Ритмы сообщества', style: t.textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Публичная лента для взрослых. При открытии приложение подключится к Supabase. Данные устройств и личные записи останутся на телефоне.',
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: loadFeed,
                child: const Text('Мне есть 18 · Открыть ленту'),
              ),
            ] else if (live && (tab == 2 ? reading : loading))
              const LinearProgressIndicator()
            else if (live && (tab == 2 ? localError : feedError) != null) ...[
              Text((tab == 2 ? localError : feedError)!),
              TextButton(
                onPressed: tab == 2
                    ? (busy.isEmpty ? loadSaved : null)
                    : loadFeed,
                child: const Text('Повторить'),
              ),
            ] else if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 48),
                child: Column(
                  children: [
                    SizedBox(
                      height: 120,
                      child: WaveArt(color: t.colorScheme.primary, heart: true),
                    ),
                    Text(
                      query.isEmpty
                          ? live && tab != 2
                                ? 'Публикаций пока нет'
                                : 'Здесь будут твои ритмы'
                          : 'Ничего не найдено',
                      style: t.textTheme.titleLarge,
                    ),
                    Text(
                      query.isEmpty
                          ? live && tab != 2
                                ? 'Загляни сюда позже'
                                : 'Нажми на закладку в ленте'
                          : 'Попробуй другое название',
                    ),
                  ],
                ),
              ),
            for (final b in list) card(b, t),
            if (live && tab != 2 && more && !loading && feedError == null)
              TextButton(
                onPressed: () => loadFeed(next: true),
                child: const Text('Показать ещё'),
              ),
          ],
        ),
      ),
    );
  }

  Widget card(_Beat b, ThemeData t) {
    final s = t.colorScheme;
    final accent = b.seed.isOdd ? s.tertiary : s.onPrimaryContainer;
    final value = votes[b.seed] ?? 0;
    final isSaved = marked(b);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: s.surface,
        borderRadius: BorderRadius.circular(26),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                Color.alphaBlend(accent.withValues(alpha: .15), s.surface),
                s.surface,
              ],
            ),
          ),
          child: InkWell(
            onTap: () => details(b),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: () => author(b),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 15,
                                backgroundColor: accent.withValues(alpha: .14),
                                child: Icon(
                                  b.seed.isOdd
                                      ? Icons.nights_stay_rounded
                                      : Icons.bolt_rounded,
                                  color: accent,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '@${b.author}',
                                  style: TextStyle(color: s.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: isSaved
                            ? 'Убрать из сохранённых'
                            : 'Сохранить',
                        onPressed: pending(b) ? null : () => save(b),
                        icon: Icon(
                          isSaved
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                  Text(b.title, style: t.textTheme.titleLarge),
                  _Bars(seed: b.seed, height: 66, preview: b.post?.preview),
                  Text(
                    '${b.info} · ${channels(b)}',
                    style: TextStyle(color: s.onSurfaceVariant),
                  ),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (social && b.post != null && tab != 2)
                        ...reactionButtons(b.post!, accent)
                      else if (live)
                        Text('♥ ${b.likes}')
                      else
                        TextButton.icon(
                          onPressed: () => vote(b, 1),
                          icon: Icon(
                            value == 1
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: accent,
                          ),
                          label: Text('${b.likes + (value == 1 ? 1 : 0)}'),
                        ),
                      if (!live)
                        IconButton(
                          tooltip: 'Не нравится',
                          onPressed: () => vote(b, -1),
                          icon: Icon(
                            value == -1
                                ? Icons.thumb_down_rounded
                                : Icons.thumb_down_outlined,
                            size: 19,
                          ),
                        ),
                      TextButton(
                        onPressed: () => details(b),
                        child: const Text('Подробнее'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> reactionButtons(CommunityPost post, Color accent) {
    final id = post.id;
    final own = post.author == widget.session!.author;
    final disabled = own || ratingBusy.contains(id) || loading;
    return [
      for (final v in [1, -1])
        TextButton.icon(
          onPressed: disabled ? null : () => rate(post, v),
          icon: Icon(
            v == 1
                ? (ratings[id] == 1
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded)
                : (ratings[id] == -1
                      ? Icons.thumb_down_rounded
                      : Icons.thumb_down_outlined),
            semanticLabel: v == 1 ? 'Нравится' : 'Не нравится',
            color: ratings[id] == v ? accent : null,
            size: 20,
          ),
          label: Text(
            '${v == 1 ? totals[id]?.likes ?? post.likes : totals[id]?.dislikes ?? post.dislikes}',
          ),
        ),
    ];
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.seed, required this.height, this.preview});
  final List<int>? preview;
  final int seed;
  final double height;
  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Semantics(
      label: 'График ритма',
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            for (int i = 0; i < (preview?.length ?? 48); i++)
              Expanded(
                child: Center(
                  child: Container(
                    width: 3.5,
                    height: preview != null
                        ? 4 + height * .68 * preview![i] / 100
                        : 4 +
                              height *
                                  .68 *
                                  math.pow(math.sin(i * .14 * seed + .3), 2) *
                                  (.72 + .28 * math.sin(i * .64 + seed)),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: Color.lerp(
                        s.onPrimaryContainer,
                        s.tertiary,
                        i / 47,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
