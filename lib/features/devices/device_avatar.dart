import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Only remove near-white pixels connected to the border. Preserve white
/// details enclosed by the product outline and existing transparency.
void clearWhiteBorder(Uint8List rgba, int width) {
  final pending = <int>[];
  void visit(int i) {
    if (rgba[i + 3] == 0 ||
        rgba[i] < 242 ||
        rgba[i + 1] < 242 ||
        rgba[i + 2] < 242) {
      return;
    }
    rgba.fillRange(i, i + 4, 0);
    pending.add(i);
  }

  final stride = width * 4;
  for (var i = 0; i < rgba.length; i += 4) {
    if (i < stride ||
        i >= rgba.length - stride ||
        i % stride == 0 ||
        i % stride == stride - 4) {
      visit(i);
    }
  }
  while (pending.isNotEmpty) {
    final i = pending.removeLast();
    if (i >= stride) visit(i - stride);
    if (i + stride < rgba.length) visit(i + stride);
    if (i % stride > 0) visit(i - 4);
    if (i % stride < stride - 4) visit(i + 4);
  }
}

Future<Uint8List> deviceThumbnail(Uint8List data) async {
  final codec = await ui.instantiateImageCodec(
    data,
    targetWidth: 192,
    allowUpscaling: false,
  );
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final pixels = (await image.toByteData())!.buffer.asUint8List();
      clearWhiteBorder(pixels, image.width);
      final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: image.width,
        height: image.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      try {
        final processed = await descriptor.instantiateCodec();
        try {
          final result = (await processed.getNextFrame()).image;
          try {
            return (await result.toByteData(format: ui.ImageByteFormat.png))!
                .buffer
                .asUint8List();
          } finally {
            result.dispose();
          }
        } finally {
          processed.dispose();
        }
      } finally {
        descriptor.dispose();
        buffer.dispose();
      }
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// The catalog CDN can stall after its first 16 KiB. Validate each range
/// before appending, and accept a full 200 response from other servers.
Future<Uint8List> downloadDeviceImage(http.Client client, Uri uri) async {
  const maxBytes = 5 * 1024 * 1024;
  const timeout = Duration(seconds: 20);
  final bytes = BytesBuilder(copy: false);
  int? total;
  String? etag;
  do {
    final offset = bytes.length;
    final req = http.Request('GET', uri);
    if (uri.host == 'image.zlmicro.com') {
      req.headers['Range'] = 'bytes=$offset-${offset + 12287}';
      if (etag != null) req.headers['If-Range'] = etag;
    }
    final response = await client.send(req).timeout(timeout);
    int? end;
    if (response.statusCode == 206) {
      final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
          .firstMatch(response.headers['content-range'] ?? '');
      if (match == null || int.parse(match[1]!) != offset) {
        throw const FormatException();
      }
      end = int.parse(match[2]!);
      total ??= int.parse(match[3]!);
      if (total != int.parse(match[3]!) ||
          total > maxBytes ||
          end < offset ||
          end >= total) {
        throw const FormatException();
      }
      etag ??= response.headers['etag'];
    } else if (response.statusCode == 200) {
      bytes.clear();
    } else {
      throw HttpException('Image HTTP ${response.statusCode}');
    }
    await for (final chunk in response.stream.timeout(timeout)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) throw const FormatException();
    }
    if (end == null) break;
    if (bytes.length != end + 1) throw const FormatException();
  } while (bytes.length < total!);
  return bytes.takeBytes();
}

Future<Uint8List> _load(String url) async {
  final uri = Uri.parse(url.trim());
  if (!['https', 'http'].contains(uri.scheme) || uri.host.isEmpty) {
    throw const FormatException();
  }
  File? file;
  try {
    final dir = await getApplicationCacheDirectory();
    file = File('${dir.path}/nw-${sha256.convert(utf8.encode(url))}.png');
    if (await file.exists()) {
      final cached = await file.readAsBytes();
      if (cached.isNotEmpty) return cached;
    }
  } catch (_) {
    file = null;
  }
  final client = http.Client();
  try {
    final data = await downloadDeviceImage(client, uri);
    Uint8List thumb;
    try {
      thumb = await deviceThumbnail(data);
    } catch (_) {
      // A failure in background removal should not hide a valid image.
      return data;
    }
    try {
      await file?.writeAsBytes(thumb);
    } on IOException {
      /* Cache is optional. */
    }
    return thumb;
  } finally {
    client.close();
  }
}

class DeviceAvatar extends StatefulWidget {
  const DeviceAvatar({super.key, required this.url});
  final String url;
  @override
  State<DeviceAvatar> createState() => _DeviceAvatarState();
}

class _DeviceAvatarState extends State<DeviceAvatar> {
  Future<Uint8List> _fetch(String url) async {
    try {
      return await _load(url);
    } catch (_) {
      if (!mounted || widget.url != url) rethrow;
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted || widget.url != url) rethrow;
      return _load(url);
    }
  }

  late Future<Uint8List> _future = _fetch(widget.url);
  @override
  void didUpdateWidget(DeviceAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != oldWidget.url) _future = _fetch(widget.url);
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final fallback = Icon(Icons.graphic_eq_rounded, color: color, size: 28);
    return Container(
      width: 52,
      height: 52,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(16),
      ),
      child: widget.url.isEmpty
          ? fallback
          : FutureBuilder<Uint8List>(
              future: _future,
              builder: (ctx, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    ),
                  );
                }
                if (snapshot.hasData) {
                  return Image.memory(
                    snapshot.data!,
                    fit: BoxFit.contain,
                    errorBuilder: (ctx, e, s) => fallback,
                  );
                }
                return IconButton(
                  tooltip: 'Загрузить снова',
                  onPressed: () => setState(() => _future = _fetch(widget.url)),
                  icon: fallback,
                );
              },
            ),
    );
  }
}
