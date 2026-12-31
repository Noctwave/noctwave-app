import 'package:material_ui/material_ui.dart';

import '../../core/network/ai_plan.dart';

class AiSettings extends StatefulWidget {
  const AiSettings({super.key});
  @override
  State<AiSettings> createState() => _AiSettingsState();
}

class _AiSettingsState extends State<AiSettings> {
  static const providers = {
    'OpenAI': 'https://api.openai.com/v1/chat/completions',
    'OpenRouter': 'https://openrouter.ai/api/v1/chat/completions',
    'Свой сервер': '',
  };
  final url = TextEditingController(
    text: AiConnection.current?.endpoint.toString() ?? providers.values.first,
  );
  final model = TextEditingController(text: AiConnection.current?.model);
  final secret = TextEditingController(text: AiConnection.current?.key);
  String? error;
  @override
  void dispose() {
    url.dispose();
    model.dispose();
    secret.dispose();
    super.dispose();
  }

  void save() {
    final uri = AiConnection.resolveEndpoint(url.text);
    if (uri == null || model.text.trim().isEmpty) {
      setState(
        () => error = 'Укажи адрес HTTPS без параметров и название модели.',
      );
      return;
    }
    AiConnection.current = AiConnection(
      uri,
      model.text.trim(),
      secret.text.trim(),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final endpoint = AiConnection.resolveEndpoint(url.text);
    final provider = providers.values.contains(endpoint?.toString())
        ? endpoint.toString()
        : '';
    return Scaffold(
      appBar: AppBar(title: const Text('Подключение ИИ')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(20),
        children: [
          Text('Провайдер', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Нужен API с поддержкой потоковых ответов Chat Completions.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final p in providers.entries)
                ChoiceChip(
                  label: Text(p.key),
                  showCheckmark: false,
                  selected: provider == p.value,
                  onSelected: (selected) {
                    if (!selected) return;
                    setState(() {
                      secret.clear();
                      model.clear();
                      error = null;
                      url.text = p.value;
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 20),
          TextField(
            controller: url,
            onChanged: (_) => setState(() {
              secret.clear();
              error = null;
            }),
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Адрес API',
              hintText: 'https://example.com/v1',
              helperText: 'При изменении адреса ключ очищается',
              helperMaxLines: 3,
            ),
          ),
          if (url.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Text(
                endpoint == null
                    ? 'Проверь адрес HTTPS без логина и параметров'
                    : 'Запросы пойдут на $endpoint',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: endpoint == null
                      ? scheme.error
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
          const SizedBox(height: 20),
          TextField(
            controller: model,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'ID модели'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: secret,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'API-ключ',
              prefixIcon: Icon(Icons.key_rounded),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ключ и настройки подключения хранятся в памяти до закрытия приложения.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          const SizedBox(height: 24),
          FilledButton(onPressed: save, child: const Text('Применить')),
          if (AiConnection.current != null)
            TextButton(
              onPressed: () {
                AiConnection.current = null;
                Navigator.pop(context);
              },
              child: const Text('Отключить и забыть ключ'),
            ),
        ],
      ),
    );
  }
}
