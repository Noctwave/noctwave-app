import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/models/device_profile.dart';
import '../../core/network/zlmicro_api.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/noctwave_sheet.dart';
import '../../core/theme/wave_art.dart';
import 'add_device_page.dart';

Future<DeviceProfile?> showAddDeviceSheet(
  BuildContext context,
  LocalStore store,
) {
  return showNoctwaveSheet<DeviceProfile>(
    context,
    title: 'Добавить устройство',
    builder: (_) => _AddDevice(store: store),
  );
}

enum _Method { camera, keyboard }

class _AddDevice extends StatefulWidget {
  const _AddDevice({required this.store});
  final LocalStore store;

  @override
  State<_AddDevice> createState() => _AddDeviceState();
}

class _AddDeviceState extends State<_AddDevice> {
  final _code = TextEditingController();
  ZlmicroApi? _api;
  _Method? _method;
  ImportException? _error;
  bool _loading = false;

  @override
  void dispose() {
    _code.dispose();
    _api?.dispose();
    super.dispose();
  }

  void _switchTo(_Method? method) {
    setState(() {
      _error = null;
      _method = method;
      if (method == _Method.camera) _code.clear();
    });
  }

  Future<void> _catalog() async {
    FocusScope.of(context).unfocus();
    final added = await Navigator.of(context).push<DeviceProfile>(
      MaterialPageRoute(builder: (_) => AddDevicePage(store: widget.store)),
    );
    if (mounted && added != null && ModalRoute.of(context)!.isCurrent) {
      Navigator.pop(context, added);
    }
  }

  Future<void> _find() async {
    if (_loading || !ModalRoute.of(context)!.isCurrent) return;
    if (_code.text.trim().isEmpty) {
      setState(() => _error = const ImportException('Введи код с коробки'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final profile = await (_api ??= ZlmicroApi()).fetchDevice(_code.text);
      // Закрытая панель остаётся mounted до конца анимации.
      if (!mounted || !ModalRoute.of(context)!.isCurrent) return;
      await widget.store.saveDevices(widget.store.loadDevices()..add(profile));
      if (mounted && ModalRoute.of(context)!.isCurrent) {
        Navigator.pop(context, profile);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is ImportException
            ? error
            : const ImportException(
                'Не удалось сохранить устройство',
                hint: 'Проверь свободное место на телефоне и попробуй ещё раз.',
                retryable: true,
              );
      });
    }
  }

  void _onBarcode(BarcodeCapture capture) {
    if (!mounted || _method != _Method.camera || _loading || _error != null) {
      return;
    }
    for (final barcode in capture.barcodes) {
      if (barcode.format != BarcodeFormat.qrCode &&
          barcode.format != BarcodeFormat.ean13) {
        continue;
      }
      final raw = barcode.rawValue?.trim() ?? '';
      // Не объединяем цифры из разных частей ссылки в чужой код.
      final matches = RegExp(
        r'(?:^|[?&])(?:barcode|code)=(\d+)(?=[&#]|$)',
        caseSensitive: false,
      ).allMatches(raw);
      final digits = matches.length == 1 ? matches.first[1]! : raw;
      if (!RegExp(r'^\d+$').hasMatch(digits)) continue;
      _code.text = digits;
      unawaited(_find());
      return;
    }
    if (capture.barcodes.isNotEmpty) {
      setState(
        () => _error = const ImportException(
          'Не удалось прочитать код',
          hint:
              'Наведи камеру на код модели на коробке или введи цифры вручную.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_method == null) return _choices();
    final scan = _method == _Method.camera;
    final error = _error;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!scan)
          TextField(
            controller: _code,
            readOnly: _loading,
            autofocus: true,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.search,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 26,
              letterSpacing: 3,
              fontWeight: FontWeight.w700,
            ),
            decoration: InputDecoration(
              labelText: 'Код с коробки',
              floatingLabelBehavior: FloatingLabelBehavior.always,
              floatingLabelStyle: TextStyle(
                color: scheme.onPrimaryContainer,
                fontSize: 18,
                letterSpacing: 0,
              ),
              hintText: '····',
              hintStyle: TextStyle(
                color: scheme.onSurfaceVariant.withValues(alpha: .6),
              ),
              fillColor: Theme.of(context).scaffoldBackgroundColor,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 20,
              ),
            ),
            onSubmitted: (_) => _find(),
          )
        else if (_loading || error != null) ...[
          if (_code.text.isNotEmpty)
            Text(
              'Код · ${_code.text}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
        ] else
          _scanner(),
        if (error != null) ...[const SizedBox(height: 12), _errorPanel(error)],
        const SizedBox(height: 14),
        if (_loading)
          Semantics(
            liveRegion: true,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Column(
                children: [
                  Text('Ищем модель…'),
                  SizedBox(height: 12),
                  LinearProgressIndicator(),
                ],
              ),
            ),
          )
        else ...[
          if (!scan || error?.retryable == true)
            FilledButton.icon(
              onPressed: _find,
              icon: Icon(
                error?.retryable == true
                    ? Icons.refresh_rounded
                    : Icons.search_rounded,
              ),
              label: Text(
                error?.retryable == true
                    ? 'Повторить поиск'
                    : 'Найти и добавить',
              ),
            )
          else if (error != null)
            FilledButton.icon(
              onPressed: () => _switchTo(_Method.camera),
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('Сканировать снова'),
            ),
          if (scan)
            TextButton.icon(
              onPressed: () => _switchTo(_Method.keyboard),
              icon: const Icon(Icons.dialpad_rounded, size: 19),
              label: Text(
                _code.text.isEmpty ? 'Ввести код вручную' : 'Исправить код',
              ),
            ),
          if (error != null)
            TextButton(
              onPressed: _catalog,
              child: const Text('Выбрать вручную'),
            )
          else if (!scan)
            TextButton(
              onPressed: () => _switchTo(null),
              child: const Text('Другой способ'),
            ),
        ],
      ],
    );
  }

  Widget _errorPanel(ImportException error) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.error;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, color: color, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    error.message,
                    style: theme.textTheme.titleMedium?.copyWith(color: color),
                  ),
                  if (error.hint.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(error.hint),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scanner() {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SizedBox(
          height: 240,
          child: MobileScanner(
            onDetect: _onBarcode,
            overlayBuilder: (_, _) => const Align(
              alignment: Alignment.bottomCenter,
              child: ColoredBox(
                color: Colors.black54,
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Наведи камеру на QR-код или штрихкод',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
            errorBuilder: (_, error) => Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Icon(
                      Icons.no_photography_outlined,
                      size: 36,
                      color: scheme.tertiary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Камера недоступна',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? 'Разреши доступ к камере в настройках телефона или введи код вручную.'
                          : 'Можно ввести код с коробки вручную.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _choices() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Найденная модель сразу появится в списке устройств.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (ctx, box) {
            final compact =
                box.maxWidth < 282 ||
                MediaQuery.textScalerOf(ctx).scale(16) > 18;
            final buttons = [
              for (final (method, icon, title) in const [
                (
                  _Method.camera,
                  Icons.qr_code_scanner_rounded,
                  'Сканировать QR-код',
                ),
                (_Method.keyboard, Icons.dialpad_rounded, 'Ввести код'),
              ])
                if (compact)
                  WaveAction(
                    icon: icon,
                    title: title,
                    highlight: method == _Method.keyboard,
                    onTap: () => _switchTo(method),
                  )
                else
                  Expanded(child: _methodTile(method, icon, title)),
            ];
            if (compact) return Column(children: buttons);
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: buttons,
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        WaveAction(
          icon: Icons.tune_rounded,
          title: 'Выбрать вручную',
          subtitle: 'Офлайн-каталог и свой профиль',
          onTap: _catalog,
        ),
      ],
    );
  }

  Widget _methodTile(_Method method, IconData icon, String title) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scan = method == _Method.camera;
    final ink = scan ? scheme.onPrimaryContainer : scheme.tertiary;
    final background = scan
        ? scheme.primaryContainer
        : Color.alphaBlend(ink.withValues(alpha: .13), scheme.surface);
    return Material(
      color: background,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: () => _switchTo(method),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 6,
              height: 62,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    stops: const [0, .28, .62],
                    colors: [
                      background,
                      background,
                      background.withValues(alpha: 0),
                    ],
                  ),
                ),
                child: WaveArt(color: ink),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(icon, size: 31, color: ink),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        height: 1.15,
                      ),
                    ),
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
