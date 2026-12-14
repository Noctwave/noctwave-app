import 'package:flutter_test/flutter_test.dart';
import 'package:noctwave_app/core/ble/rf_payload_encoder.dart';

void main() {
  const wbMse = <int>[0x77, 0x62, 0x4D, 0x53, 0x45];

  String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join();

  group('Контрольные векторы против оригинального RfPayloadEncoder.java', () {
    test('wbMSE + 0x00 → эталонный стоп-пакет (ТЗ 5.3 / декомпиль)', () {
      final out = RfPayloadEncoder.encodeCommand(wbMse, 0x00);
      expect(hex(out), '6DB643CE97FE427CE5157D');
    });

    test('wbMSE + 0x11 → режим 1 = F41D7C (OpenSpouse Mode 1)', () {
      final out = RfPayloadEncoder.encodeCommand(wbMse, 0x11);
      expect(hex(out).substring(16), 'F41D7C');
    });

    test('wbMSE + 0x19 → режим 9 = FC55F0 (OpenSpouse Mode 9)', () {
      final out = RfPayloadEncoder.encodeCommand(wbMse, 0x19);
      expect(hex(out).substring(16), 'FC55F0');
    });

    test('wbMSE + 0x31 → CH1 режим 1 = D41F5D (mcontrol, HCI-лог)', () {
      final out = RfPayloadEncoder.encodeCommand(wbMse, 0x31);
      expect(hex(out).substring(16), 'D41F5D');
    });

    test('wbMSE + 0x41 → CH2 режим 1 = A4982E (mcontrol, HCI-лог)', () {
      final out = RfPayloadEncoder.encodeCommand(wbMse, 0x41);
      expect(hex(out).substring(16), 'A4982E');
    });

    test('airPrefixHex(wbMSE) = 6DB643CE97FE427C', () {
      expect(RfPayloadEncoder.airPrefixHex(wbMse), '6DB643CE97FE427C');
    });

    test('длина эфирного пакета = 11 байт (addr5+18+payload1+2-15)', () {
      final out = RfPayloadEncoder.encodeCommand(wbMse, 0x00);
      // Адрес 5 байт + payload 1 байт → 5+18+1+2 = 26, минус 15 = 11.
      expect(out.length, 11);
    });
  });
}
