import 'package:material_ui/material_ui.dart';

/// Общая панель действий. В режиме с собственным списком прокруткой управляет
/// содержимое, например редактор порядка режимов.
Future<T?> showNoctwaveSheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required WidgetBuilder builder,
  bool scrollable = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final scheme = theme.colorScheme;
      final content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: theme.textTheme.titleLarge),
                ),
              ),
              IconButton(
                tooltip: 'Закрыть',
                onPressed: () => Navigator.pop(ctx),
                icon: CircleAvatar(
                  radius: 16,
                  backgroundColor: scheme.onSurface.withValues(alpha: .08),
                  foregroundColor: scheme.onSurface,
                  child: const Icon(Icons.close_rounded, size: 19),
                ),
              ),
            ],
          ),
          if (subtitle != null)
            Text(subtitle, style: TextStyle(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          if (scrollable)
            Builder(builder: builder)
          else
            Flexible(child: Builder(builder: builder)),
        ],
      );
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.all(10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: scheme.outlineVariant),
              gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                stops: const [0, .6, 1],
                colors: [
                  Color.lerp(scheme.surface, scheme.primaryContainer, .65)!,
                  scheme.surface,
                  scheme.surface,
                ],
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 10, bottom: 4),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: .34),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                    child: scrollable
                        ? SingleChildScrollView(child: content)
                        : content,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class WaveAction extends StatelessWidget {
  const WaveAction({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.destructive = false,
    this.highlight = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool destructive;
  final bool highlight;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = destructive
        ? scheme.error
        : highlight
        ? scheme.tertiary
        : scheme.onPrimaryContainer;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: (destructive ? color : scheme.onSurface).withValues(
          alpha: destructive ? .08 : .05,
        ),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(9),
                    child: Icon(icon, size: 21, color: color),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: destructive ? color : scheme.onSurface,
                        ),
                      ),
                      if (subtitle != null)
                        Text(subtitle!, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (trailing != null)
                  trailing!
                else if (!destructive)
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<String?> showNameSheet(
  BuildContext context, {
  required String title,
  required String initialValue,
  String cancelLabel = 'Отмена',
}) {
  var name = initialValue.trim();
  return showNoctwaveSheet<String>(
    context,
    title: title,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        void save() {
          if (name.isNotEmpty) Navigator.pop(ctx, name);
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              initialValue: initialValue,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Название'),
              onChanged: (value) => update(() => name = value.trim()),
              onFieldSubmitted: (_) => save(),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: name.isEmpty ? null : save,
              child: const Text('Сохранить'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(cancelLabel),
            ),
          ],
        );
      },
    ),
  );
}
