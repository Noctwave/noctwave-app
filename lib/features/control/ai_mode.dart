import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../core/models/device_profile.dart';
import '../../core/theme/wave_art.dart';
import '../../core/network/ai_plan.dart';
import '../profile/ai_settings.dart';
import '../../core/storage/local_store.dart';

class AiMode extends StatefulWidget {
  const AiMode({
    super.key,
    required this.deviceId,
    required this.store,
    required this.channels,
    this.generateSteps = generatePlan,
    required this.send,
    required this.stop,
  });
  final Stream<AiStep> Function(
    http.Client,
    AiConnection,
    Set<int>,
    int,
    String,
  )
  generateSteps;
  final String deviceId;
  final LocalStore? store;
  final List<DeviceChannel> channels;
  final void Function(String, String) send;
  final VoidCallback stop;
  @override
  State<AiMode> createState() => _AiModeState();
}

class _AiModeState extends State<AiMode> {
  final prompt = TextEditingController();
  final allowed = <int>{1};
  final plan = <AiStep>[];
  int channel = 0, limit = 30, epoch = 0, index = 0;
  bool streaming = false, playing = false;
  String? message;
  Timer? timer;
  final scroll = ScrollController();
  bool expanded = false, details = false;
  int stepStarted = 0;
  bool completed = false;
  void invalidate() {
    plan.clear();
    details = false;
    completed = false;
    message = null;
  }

  http.Client? client;
  final clock = Stopwatch();
  DeviceChannel get selected => widget.channels[channel];
  List<String> get commands =>
      selected.presets.isNotEmpty &&
          selected.presets.every((p) => p.id.startsWith('remote_'))
      ? selected.presets.map((p) => p.cmdHex).toList()
      : selected.intensityStepsHex.skip(1).toList();

  late final Map<String, dynamic> draft;
  @override
  void initState() {
    super.initState();
    draft = widget.store?.aiDraft(widget.deviceId) ?? {};
    prompt.text = draft['prompt'] as String? ?? '';
    limit = (draft['limit'] as int? ?? 30).clamp(10, 300);
    final saved = widget.channels.indexWhere((c) => c.id == draft['channel']);
    if (saved >= 0) channel = saved;
    if (widget.channels.isNotEmpty) _restoreButtons();
  }

  void _restoreButtons() {
    final buttons = draft['buttons.${selected.id}'] as List?;
    allowed
      ..clear()
      ..addAll(
        (buttons ?? [1]).whereType<int>().where(
          (n) => n > 0 && n <= commands.length,
        ),
      );
  }

  void _save() {
    draft['prompt'] = prompt.text;
    draft['limit'] = limit;
    draft['channel'] = selected.id;
    draft['buttons.${selected.id}'] = allowed.toList();
    unawaited(widget.store?.saveAiDraft(widget.deviceId, draft));
  }

  void cancel() {
    epoch++;
    timer?.cancel();
    client?.close();
    client = null;
    clock.stop();
    streaming = false;
    playing = false;
  }

  @override
  void dispose() {
    cancel();
    scroll.dispose();
    prompt.dispose();
    super.dispose();
  }

  void finish(String status, {bool keep = false}) {
    final sent = playing;
    cancel();
    if (sent) widget.stop();
    setState(() {
      message = status;
      completed = keep;
      if (!keep) plan.clear();
    });
  }

  Future<void> generate() async {
    FocusScope.of(context).unfocus();
    final api = AiConnection.current;
    if (api == null || allowed.isEmpty || streaming || playing) return;
    final id = ++epoch;
    final connection = http.Client();
    client = connection;
    setState(() {
      streaming = true;
      expanded = false;
      invalidate();
      scroll.jumpTo(0);
      message = null;
      index = 0;
    });
    try {
      await for (final step in widget.generateSteps(
        connection,
        api,
        {...allowed},
        limit,
        prompt.text.trim(),
      )) {
        if (!mounted || epoch != id) return;
        setState(() => plan.add(step));
      }
      if (mounted && epoch == id) setState(() => streaming = false);
    } catch (error) {
      if (mounted && epoch == id) {
        finish(switch (error) {
          TimeoutException() => 'Модель не ответила за минуту.',
          http.ClientException(message: 'HTTP 401' || 'HTTP 403') =>
            'Проверь API-ключ и доступ к модели.',
          http.ClientException(message: 'HTTP 404') =>
            'Проверь адрес API и ID модели.',
          http.ClientException(message: 'HTTP 429') =>
            'Лимит запросов исчерпан. Попробуй позже.',
          http.ClientException(:final message)
              when message.startsWith('HTTP ') =>
            'Ошибка API · $message',
          FormatException() =>
            'Ответ не соответствует формату или выбранным ограничениям.',
          _ =>
            'Соединение прервано. Проверь сеть и поддержку потоковых ответов.',
        });
      }
    } finally {
      connection.close();
    }
  }

  void play() {
    if (playing || plan.isEmpty) return;
    final id = epoch;
    clock
      ..reset()
      ..start();
    scroll.jumpTo(0);
    completed = false;
    message = null;
    expanded = false;
    playing = true;
    index = 0;
    void next() {
      if (!mounted || id != epoch) return;
      if (index >= plan.length) {
        finish(
          streaming ? 'Поток не успел. Остановлено.' : 'Сеанс завершён',
          keep: !streaming,
        );
        return;
      }
      final step = plan[index];
      final remaining = limit * 1000 - clock.elapsedMilliseconds;
      if (remaining <= 0 || !allowed.contains(step.button)) {
        finish('Остановлено');
        return;
      }
      widget.send(selected.id, commands[step.button - 1]);
      stepStarted = clock.elapsedMilliseconds;
      setState(() => index++);
      timer = Timer(
        Duration(milliseconds: (step.seconds * 1000).clamp(1, remaining)),
        next,
      );
    }

    next();
  }

  Future<void> settings() async {
    final before = AiConnection.current;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const AiSettings()),
    );
    if (mounted) {
      setState(() {
        if (before != AiConnection.current) invalidate();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.channels.isEmpty) {
      return const Center(child: Text('Нет каналов'));
    }
    final api = AiConnection.current;
    final busy = playing || streaming;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final ink = theme.colorScheme.onSurface;
    final buttons = allowed.toList()..sort();
    final total = plan.fold<int>(0, (n, s) => n + s.seconds);
    final current = playing ? plan[index - 1] : null;
    final last = plan.isEmpty ? null : plan.last;
    final title = playing
        ? 'Сейчас · №${current!.button}'
        : streaming
        ? 'ИИ составляет план'
        : completed
        ? 'Сеанс завершён'
        : plan.isEmpty
        ? 'Новый сценарий'
        : 'План готов';
    return ListView(
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  accent.withValues(alpha: .16),
                  theme.colorScheme.surface,
                ),
                theme.colorScheme.surface,
              ],
            ),
            border: Border.all(color: accent.withValues(alpha: .24)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    color: theme.colorScheme.tertiary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleMedium),
                  ),
                  Text(
                    plan.isEmpty ? 'до $limit с' : '$total / $limit с',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (plan.isEmpty && streaming)
                const LinearProgressIndicator()
              else if (plan.isEmpty) ...[
                if (MediaQuery.viewInsetsOf(context).bottom == 0 &&
                    MediaQuery.sizeOf(context).height > 660)
                  SizedBox(
                    height: 80,
                    width: double.infinity,
                    child: WaveArt(color: accent),
                  ),
                Text(
                  'Здесь появятся шаги и время каждого режима.',
                  style: theme.textTheme.bodySmall,
                ),
              ] else ...[
                _Timeline(
                  steps: List.of(plan),
                  active: playing ? index - 1 : -1,
                  started: stepStarted,
                  clock: clock,
                  finished: completed,
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: () => setState(() => details = !details),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            playing
                                ? 'Шаг $index из ${plan.length} · ${current!.seconds} с'
                                : streaming
                                ? 'Добавлено №${last!.button} · ${last.seconds} с'
                                : 'Все шаги · ${plan.length}',
                          ),
                        ),
                        Icon(details ? Icons.expand_less : Icons.expand_more),
                      ],
                    ),
                  ),
                ),
                if (details)
                  SizedBox(
                    height: (plan.length * 36.0).clamp(36, 180),
                    child: ListView.builder(
                      primary: false,
                      itemExtent: 36,
                      itemCount: plan.length,
                      itemBuilder: (_, i) {
                        final step = plan[i];
                        return Row(
                          children: [
                            SizedBox(
                              width: 44,
                              child: Text(
                                '${i + 1}.',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            Expanded(child: Text('Кнопка №${step.button}')),
                            if (playing && i == index - 1)
                              Icon(Icons.play_arrow_rounded, color: accent),
                            Text('${step.seconds} с'),
                          ],
                        );
                      },
                    ),
                  ),
              ],
              if (message != null && !completed)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(message!),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (plan.isNotEmpty && !playing)
          FilledButton.icon(
            onPressed: play,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              streaming
                  ? 'Запустить в потоке'
                  : completed
                  ? 'Повторить'
                  : 'Запустить план',
            ),
          ),
        if (busy)
          OutlinedButton(
            onPressed: () => finish('Остановлено'),
            child: Text(playing ? 'Завершить сеанс' : 'Отменить генерацию'),
          ),
        if (!busy) ...[
          TextField(
            controller: prompt,
            maxLength: 500,
            minLines: 1,
            maxLines: 3,
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            onChanged: (_) {
              _save();
              setState(invalidate);
            },
            decoration: InputDecoration(
              labelText: 'Пожелания',
              hintText: 'Плавное начало, короткие смены',
              counterText: '',
              filled: true,
              fillColor: theme.colorScheme.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            tileColor: theme.colorScheme.surface,
            iconColor: theme.colorScheme.onPrimaryContainer,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            dense: true,
            leading: const Icon(Icons.tune_rounded),
            title: Text(
              buttons.isEmpty ? 'Выбери кнопки' : '№ ${buttons.join(' · ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: widget.channels.length > 1 ? Text(selected.name) : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$limit с'),
                Icon(expanded ? Icons.expand_less : Icons.expand_more),
              ],
            ),
            onTap: () => setState(() => expanded = !expanded),
          ),
          const SizedBox(height: 12),
          if (expanded) ...[
            if (widget.channels.length > 1)
              Wrap(
                spacing: 8,
                children: [
                  for (final (i, ch) in widget.channels.indexed)
                    ChoiceChip(
                      label: Text(ch.name),
                      selected: i == channel,
                      onSelected: busy
                          ? null
                          : (_) => setState(() {
                              channel = i;
                              _restoreButtons();
                              _save();
                              invalidate();
                            }),
                    ),
                ],
              ),
            const Text(
              'Разрешённые кнопки пульта',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Text(
              'Программы могут менять мощность сами. Выбирай только проверенные кнопки.',
            ),
            Wrap(
              spacing: 6,
              children: [
                for (var n = 1; n <= commands.length; n++)
                  FilterChip(
                    label: Text('№$n'),
                    selected: allowed.contains(n),
                    onSelected: busy
                        ? null
                        : (v) => setState(() {
                            invalidate();
                            if (v) {
                              allowed.add(n);
                            } else {
                              allowed.remove(n);
                            }
                            _save();
                          }),
                  ),
              ],
            ),
            Text('Лимит сеанса · $limit с'),
            Slider(
              value: limit.toDouble(),
              min: 10,
              max: 300,
              divisions: 29,
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      limit = v.round();
                      _save();
                      invalidate();
                    }),
            ),
          ],
          if (api == null)
            FilledButton.icon(
              onPressed: settings,
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Подключить ИИ'),
            )
          else ...[
            FilledButton.icon(
              onPressed: allowed.isEmpty ? null : generate,
              style: FilledButton.styleFrom(
                backgroundColor: plan.isEmpty
                    ? accent
                    : theme.colorScheme.surface,
                foregroundColor: plan.isNotEmpty
                    ? ink
                    : theme.colorScheme.onPrimary,
              ),
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(plan.isEmpty ? 'Сгенерировать' : 'Создать заново'),
            ),
            TextButton(
              onPressed: settings,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      api.model,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.settings_outlined,
                    size: 16,
                    color: ink.withValues(alpha: .65),
                  ),
                ],
              ),
            ),
            Text(
              'На ${api.endpoint.host} уйдут текст, номера кнопок и лимит. Запуск вручную.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ],
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.steps,
    required this.active,
    required this.clock,
    required this.started,
    required this.finished,
  });
  final List<AiStep> steps;
  final int active, started;
  final Stopwatch clock;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final total = steps.fold<int>(0, (sum, s) => sum + s.seconds);
    final before = steps
        .take(active < 0 ? 0 : active)
        .fold<int>(0, (sum, s) => sum + s.seconds);
    final duration = active < 0 ? 0 : steps[active].seconds * 1000;
    final elapsed = (clock.elapsedMilliseconds - started).clamp(0, duration);
    final start = (before + elapsed / 1000) / total;
    final end = finished ? 1.0 : (before + duration / 1000) / total;
    return SizedBox(
      height: 58,
      child: Stack(
        children: [
          Positioned.fill(
            bottom: 10,
            child: Row(
              children: [
                for (final (i, step) in steps.indexed)
                  Expanded(
                    flex: step.seconds,
                    child: LayoutBuilder(
                      builder: (_, c) {
                        final hsv = HSVColor.fromColor(accent);
                        final color = hsv
                            .withHue((hsv.hue + 47 * (step.button - 1)) % 360)
                            .withSaturation(.62)
                            .withValue(.93)
                            .toColor();
                        return Semantics(
                          label: 'Кнопка ${step.button}, ${step.seconds} с',
                          child: Container(
                            margin: EdgeInsets.only(
                              right: c.maxWidth > 6 ? 2 : 0,
                            ),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: color.withValues(
                                alpha: active < 0 || active == i ? 1 : .36,
                              ),
                              borderRadius: BorderRadius.circular(
                                c.maxWidth > 18 ? 9 : 2,
                              ),
                            ),
                            child: c.maxWidth < 23
                                ? null
                                : FittedBox(
                                    child: Text(
                                      '№${step.button}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: active < 0 || i == active
                                            ? Colors.black
                                            : Theme.of(context)
                                                  .colorScheme
                                                  .onSurface,
                                      ),
                                    ),
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (active >= 0 || finished)
            Positioned.fill(
              child: TweenAnimationBuilder<double>(
                key: ValueKey((active, total, started)),
                tween: Tween(begin: start, end: end),
                duration: Duration(milliseconds: duration - elapsed),
                builder: (_, v, _) => Align(
                  alignment: Alignment(2 * v - 1, 0),
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.onSurface,
                      borderRadius: BorderRadius.circular(3),
                      boxShadow: const [
                        BoxShadow(color: Colors.black38, blurRadius: 3),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
