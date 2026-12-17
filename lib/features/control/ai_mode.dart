import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../core/models/device_profile.dart';
import '../../core/network/ai_plan.dart';
import '../profile/ai_settings.dart';
import '../../core/storage/local_store.dart';

class AiMode extends StatefulWidget {
  const AiMode({
    super.key,
    required this.deviceId,
    required this.store,
    required this.channels,
    required this.send,
    required this.stop,
  });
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
    prompt.dispose();
    super.dispose();
  }

  void finish(String status) {
    final sent = playing;
    cancel();
    if (sent) widget.stop();
    setState(() {
      message = status;
      plan.clear();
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
      plan.clear();
      message = null;
      index = 0;
    });
    try {
      await for (final step in generatePlan(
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
    playing = true;
    index = 0;
    void next() {
      if (!mounted || id != epoch) return;
      if (index >= plan.length) {
        finish(streaming ? 'Поток не успел. Остановлено.' : 'Сеанс завершён');
        return;
      }
      final step = plan[index];
      final remaining = limit * 1000 - clock.elapsedMilliseconds;
      if (remaining <= 0 || !allowed.contains(step.button)) {
        finish('Остановлено');
        return;
      }
      widget.send(selected.id, commands[step.button - 1]);
      setState(() => index++);
      timer = Timer(
        Duration(milliseconds: (step.seconds * 1000).clamp(1, remaining)),
        next,
      );
    }

    next();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.channels.isEmpty) {
      return const Center(child: Text('Нет каналов'));
    }
    final api = AiConnection.current;
    final busy = playing || streaming;
    final accent = Theme.of(context).colorScheme.primary;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
      children: [
        Card(
          child: ListTile(
            leading: Icon(Icons.auto_awesome, color: accent),
            title: const Text('ИИ-пилот'),
            subtitle: Text(
              api == null
                  ? 'Настроить API'
                  : '${api.model} · ${api.endpoint.host}',
            ),
            trailing: const Icon(Icons.tune),
            enabled: !busy,
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const AiSettings()),
              );
              if (mounted) setState(plan.clear);
            },
          ),
        ),
        if (plan.isNotEmpty) ...[
          Text(
            playing
                ? 'Сейчас · кнопка ${plan[index - 1].button}'
                : 'План · ${plan.fold<int>(0, (n, s) => n + s.seconds)} с',
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: plan.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) => Chip(
                backgroundColor: playing && i == index - 1
                    ? accent.withValues(alpha: .28)
                    : null,
                label: Text('№${plan[i].button} · ${plan[i].seconds} с'),
              ),
            ),
          ),
          if (!playing)
            FilledButton.icon(
              onPressed: play,
              icon: const Icon(Icons.play_arrow),
              label: Text(streaming ? 'Запустить в потоке' : 'Запустить план'),
            ),
        ],
        if (streaming) const LinearProgressIndicator(),
        if (busy)
          OutlinedButton(
            onPressed: () => finish('Остановлено'),
            child: Text(playing ? 'Завершить сеанс' : 'Отменить генерацию'),
          ),
        if (message != null) Text(message!),
        const SizedBox(height: 12),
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
                          plan.clear();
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
                        plan.clear();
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
                  plan.clear();
                }),
        ),
        TextField(
          controller: prompt,
          enabled: !busy,
          maxLength: 500,
          maxLines: 2,
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
          onChanged: (_) {
            _save();
            setState(plan.clear);
          },
          decoration: const InputDecoration(
            labelText: 'Пожелания',
            hintText: 'Плавное начало, затем короткие смены',
          ),
        ),
        const Text(
          'Провайдеру отправятся текст, номера кнопок и лимит времени. Запуск вручную. При обрыве потока сеанс остановится.',
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.auto_awesome),
          label: const Text('Сгенерировать'),
          onPressed: busy || api == null || allowed.isEmpty ? null : generate,
        ),
      ],
    );
  }
}
