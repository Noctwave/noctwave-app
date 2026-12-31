import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps the app visible while the parent holds the screen awake.
/// STOP stays accessible even when all other controls are blocked.
class OledLockOverlay extends StatefulWidget {
  const OledLockOverlay({
    super.key,
    required this.modeLabel,
    required this.txActive,
    required this.elapsed,
    required this.onUnlock,
    required this.onStop,
  });

  final String modeLabel;
  final bool txActive;
  final String elapsed;
  final VoidCallback onUnlock;
  final Future<void> Function() onStop;

  @override
  State<OledLockOverlay> createState() => _OledLockOverlayState();
}

class _OledLockOverlayState extends State<OledLockOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hold;
  int? _pointer;

  @override
  void initState() {
    super.initState();
    _hold =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1200),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && _pointer != null) {
            _pointer = null;
            widget.onUnlock();
          }
        });
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }

  void _cancel() {
    _pointer = null;
    _hold.reset();
  }

  @override
  void dispose() {
    _hold.dispose();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const muted = Color(0xffbdbaca);
    final tint = widget.txActive
        ? const Color(0xffffa4c7)
        : const Color(0xffc7bbff);
    final compact = MediaQuery.sizeOf(context).height < 650;
    return Material(
      color: Colors.black,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 16,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Касания заблокированы',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Экран останется включённым. СТОП работает даже под замком.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: muted,
                            fontSize: 14,
                            height: 1.4,
                          ),
                        ),
                        SizedBox(height: compact ? 14 : 36),
                        Semantics(
                          button: true,
                          label: 'Разблокировать',
                          onTap: widget.onUnlock,
                          child: Listener(
                            key: const ValueKey('unlock-hold'),
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: (e) {
                              if (_pointer != null) return;
                              _pointer = e.pointer;
                              _hold.forward(from: 0);
                            },
                            onPointerMove: (e) {
                              if (e.pointer == _pointer &&
                                  (e.localPosition - const Offset(62, 62))
                                          .distance >
                                      76) {
                                _cancel();
                              }
                            },
                            onPointerUp: (e) {
                              if (e.pointer == _pointer) _cancel();
                            },
                            onPointerCancel: (e) {
                              if (e.pointer == _pointer) _cancel();
                            },
                            child: SizedBox.square(
                              dimension: 124,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 320),
                                    width: 106,
                                    height: 106,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: RadialGradient(
                                        colors: [
                                          tint.withValues(alpha: .23),
                                          tint.withValues(alpha: .055),
                                        ],
                                      ),
                                      border: Border.all(
                                        color: tint.withValues(alpha: .28),
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.lock_outline_rounded,
                                      size: 44,
                                      color: tint,
                                    ),
                                  ),
                                  Positioned.fill(
                                    child: AnimatedBuilder(
                                      animation: _hold,
                                      builder: (_, _) =>
                                          CircularProgressIndicator(
                                            strokeCap: StrokeCap.round,
                                            value: _hold.value,
                                            color: tint,
                                            backgroundColor: const Color(
                                              0xff292632,
                                            ),
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Удерживай замок 1,2 с для выхода',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: muted),
                        ),
                        SizedBox(height: compact ? 16 : 40),
                        Text(
                          widget.modeLabel,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          widget.elapsed,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 42,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        Semantics(
                          liveRegion: true,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                widget.txActive
                                    ? Icons.graphic_eq_rounded
                                    : Icons.stop_circle_outlined,
                                size: 18,
                                color: tint,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  widget.txActive
                                      ? 'Идёт передача'
                                      : 'Передача остановлена',
                                  style: TextStyle(color: tint, fontSize: 15),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const ValueKey('locked-stop'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 56),
                      backgroundColor: const Color(0xffb92345),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      _cancel();
                      unawaited(widget.onStop());
                    },
                    icon: const Icon(Icons.stop_rounded, size: 28),
                    label: const Text(
                      'СТОП',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                        letterSpacing: 1,
                      ),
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
