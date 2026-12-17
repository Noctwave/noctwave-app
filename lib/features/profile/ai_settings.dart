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
    final uri = Uri.tryParse(url.text.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        model.text.trim().isEmpty) {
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Подключение ИИ')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Выбери API с поддержкой Chat Completions и потоковых ответов. Ключ и настройки остаются в памяти до закрытия приложения.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            for (final p in providers.entries)
              ActionChip(
                label: Text(p.key),
                onPressed: () {
                  secret.clear();
                  model.clear();
                  url.text = p.value;
                },
              ),
          ],
        ),
        TextField(
          controller: url,
          onChanged: (_) => secret.clear(),
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Полный адрес API',
            helperText: 'При изменении адреса ключ очищается',
          ),
        ),
        TextField(
          controller: model,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'ID модели'),
        ),
        TextField(
          controller: secret,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'API-ключ'),
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 24),
        FilledButton(onPressed: save, child: const Text('Применить')),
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
