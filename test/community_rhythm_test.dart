import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:noctwave_app/core/models/community_rhythm.dart';
import 'package:noctwave_app/core/models/device_profile.dart';
import 'package:noctwave_app/core/network/zlmicro_api.dart';

void main() {
  final device = ZlmicroApi.parseProductResponse('4923', {
    'BroadcastPrefix': '77 62 4d 53 45',
    'ClassicId': [
      {'Id': 3},
    ],
  });
  final single = DeviceProfile.fromJson(
    device.toJson()..['hideSecondChannel'] = true,
  );
  PatternEvent point(int track, int ms, int preset) {
    final c = device.channels[track];
    return PatternEvent(
      atMs: ms,
      channelId: c.id,
      cmdHex: preset == 0 ? c.stopCmdHex : c.presets[preset - 1].cmdHex,
    );
  }

  RecordedPattern recording(List<PatternEvent> events) => RecordedPattern(
    id: 'local',
    deviceId: device.id,
    name: 'private',
    durationMs: events.last.atMs,
    events: events,
  );
  test('4923: hidden second channel, split long hold, no private fields', () {
    final result = CommunityRhythm.exportRemote(
      single,
      recording([point(0, 0, 1), point(0, 66000, 0)]),
    );
    expect(result.body, [0, 0, 0, 34, 96, 234, 0, 34, 112, 23, 0, 0]);
  });
  test('Preview matches the SQL two-channel boundary at 500 ms', () {
    final rhythm = CommunityRhythm.decode(
      Uint8List.fromList([
        0,
        0,
        0,
        100,
        0,
        0,
        1,
        40,
        244,
        1,
        0,
        0,
        244,
        1,
        1,
        0,
      ]),
      version: 1,
      durationMs: 1000,
      tracks: 2,
    );
    expect(rhythm.preview(), [...List.filled(24, 100), ...List.filled(24, 40)]);
  });
  test(
    '4923: stopping an idle second bank does not require a second track',
    () {
      final result = CommunityRhythm.exportRemote(
        device,
        recording([point(0, 0, 1), point(0, 1000, 0), point(1, 1001, 0)]),
      );
      expect(result.tracks, 1);
      expect(result.durationMs, 1000);
      expect(result.body, [0, 0, 0, 34, 232, 3, 0, 0]);
    },
  );
  test('4923: simultaneous changes on two channels and separate stops', () {
    final result = CommunityRhythm.exportRemote(
      device,
      recording([
        point(0, 0, 2),
        point(1, 0, 3),
        point(0, 1000, 0),
        point(1, 1000, 0),
      ]),
    );
    expect(result.tracks, 2);
    expect(result.body, [0, 0, 0, 67, 0, 0, 1, 100, 232, 3, 0, 0, 0, 0, 1, 0]);
  });
  test('4923: reject programs, hidden channel and abrupt ending', () {
    for (final events in [
      [point(0, 0, 4), point(0, 1000, 0)],
      [point(1, 0, 1), point(1, 1000, 0)],
      [point(0, 0, 1), point(0, 1000, 2)],
    ]) {
      expect(
        () => CommunityRhythm.exportRemote(single, recording(events)),
        throwsFormatException,
      );
    }
  });
  test(
    'Same vector as SQL, reject invalid rates, levels, tracks and length',
    () {
      CommunityRhythm decode(List<int> data) => CommunityRhythm.decode(
        Uint8List.fromList(data),
        version: 1,
        durationMs: 1000,
        tracks: 1,
      );
      expect(
        decode([0, 0, 0, 20, 144, 1, 0, 40, 88, 2, 0, 0]).points.last.atMs,
        1000,
      );
      for (final data in [
        [0, 0, 0, 101, 232, 3, 0, 0],
        [0, 0, 1, 40, 232, 3, 0, 0],
        [0, 0, 0, 20, 99, 0, 0, 40, 133, 3, 0, 0],
        [0, 0, 0],
      ]) {
        expect(() => decode(data), throwsFormatException);
      }
    },
  );
}
