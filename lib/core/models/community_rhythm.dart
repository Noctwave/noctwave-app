import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import '../data/known_devices.dart';
import 'device_profile.dart';

typedef RhythmPoint = ({int atMs, int track, int level});

/// Version, duration and track count travel in the API envelope.
/// The payload has no device identifier, name, or executable commands.
class CommunityRhythm {
  CommunityRhythm._(this.durationMs, this.tracks, List<RhythmPoint> points)
    : points = List.unmodifiable(points);

  final int durationMs;
  final int tracks;
  final List<RhythmPoint> points;
  static const maxBytes = 48000;

  List<int> preview() {
    final bars = List.filled(48, 0);
    final levels = List.filled(tracks, 0);
    var previous = 0;
    for (final p in points) {
      if (p.atMs > previous) {
        final peak = levels.reduce((a, b) => a > b ? a : b);
        for (
          var i = previous * 48 ~/ durationMs;
          i < 48 && i * durationMs < p.atMs * 48;
          i++
        ) {
          if (peak > bars[i]) bars[i] = peak;
        }
      }
      levels[p.track] = p.level;
      previous = p.atMs;
    }
    return bars;
  }

  factory CommunityRhythm.decode(
    Uint8List payload, {
    required int version,
    required int durationMs,
    required int tracks,
  }) {
    if (version != 1 ||
        durationMs < 1000 ||
        durationMs > 600000 ||
        tracks < 1 ||
        tracks > 2 ||
        payload.isEmpty ||
        payload.length > maxBytes ||
        payload.length % 4 != 0) {
      throw const FormatException('Неверные параметры ритма');
    }
    final data = ByteData.sublistView(payload);
    final last = List.filled(tracks, -100);
    final levels = List.filled(tracks, 0);
    final points = <RhythmPoint>[];
    var time = 0;
    for (var i = 0; i < payload.length; i += 4) {
      time += data.getUint16(i, Endian.little);
      final track = payload[i + 2], level = payload[i + 3];
      if (time > durationMs ||
          track >= tracks ||
          level > 100 ||
          time - last[track] < 100) {
        throw const FormatException('Недопустимый шаг ритма');
      }
      last[track] = time;
      levels[track] = level;
      points.add((atMs: time, track: track, level: level));
    }
    if (time != durationMs ||
        last.contains(-100) ||
        levels.any((n) => n != 0)) {
      throw const FormatException('Нет корректного завершения ритма');
    }
    return CommunityRhythm._(durationMs, tracks, points);
  }

  /// Only the two known wbMSE remote banks have a verified three-step
  /// mapping here. Reject custom commands and firmware programs, even when
  /// a modified local profile labels them as intensity levels.
  static ({Uint8List body, int tracks, int durationMs}) exportRemote(
    DeviceProfile device,
    RecordedPattern pattern,
  ) {
    final raw = KnownDevices.rawWbMse;
    final channels = device.activeChannels;
    if (device.id != pattern.deviceId ||
        device.manufacturerId != KnownDevices.companyId ||
        device.broadcastPrefixHex != KnownDevices.airPrefix(raw) ||
        channels.isEmpty ||
        channels.length > 2 ||
        pattern.events.length > maxBytes ~/ 4 ||
        pattern.durationMs > 600000 ||
        pattern.events.isEmpty ||
        pattern.events.last.atMs != pattern.durationMs) {
      throw const FormatException('Несовместимый профиль или запись');
    }
    for (final (i, ch) in channels.indexed) {
      final expected = KnownDevices.remoteChannel(
        raw,
        bank: i == 0 ? 0x30 : 0x40,
      );
      if (ch.id != expected.id ||
          ch.type != expected.type ||
          ch.stopCmdHex != expected.stopCmdHex ||
          !listEquals(ch.intensityStepsHex, expected.intensityStepsHex)) {
        throw const FormatException('Нет проверенной шкалы мощности');
      }
    }
    // STOP records both banks even when only the first one was used.
    final tracks =
        channels.length == 2 &&
            pattern.events.any(
              (e) =>
                  e.channelId == channels[1].id &&
                  e.cmdHex != channels[1].stopCmdHex,
            )
        ? 2
        : 1;
    final bytes = BytesBuilder();
    var time = 0;
    var lastEvent = 0;
    var previousTrack = 0;
    var previousLevel = 0;
    for (final event in pattern.events) {
      final track = channels.indexWhere((c) => c.id == event.channelId);
      final step = track < 0
          ? -1
          : channels[track].intensityStepsHex.indexOf(event.cmdHex);
      if (step < 0 ||
          event.atMs < lastEvent ||
          event.atMs > pattern.durationMs) {
        throw const FormatException('Неизвестная программа, канал или время');
      }
      lastEvent = event.atMs;
      if (track >= tracks) continue;
      // Split long gaps without creating a final interval shorter than 100 ms.
      while (event.atMs - time > 65535) {
        bytes.add([0x60, 0xea, previousTrack, previousLevel]);
        time += 60000;
      }
      final delta = event.atMs - time;
      final level = (step * 100 / 3).ceil();
      bytes.add([delta & 255, delta >> 8, track, level]);
      previousTrack = track;
      previousLevel = level;
      time = event.atMs;
    }
    final payload = bytes.takeBytes();
    CommunityRhythm.decode(
      payload,
      version: 1,
      durationMs: time,
      tracks: tracks,
    );
    return (body: payload, tracks: tracks, durationMs: time);
  }
}
