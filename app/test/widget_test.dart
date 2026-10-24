import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/core/utils/sofia_md5.dart';
import 'package:xmeye_local_pro/data/network/rtsp_url_builder.dart';
import 'package:xmeye_local_pro/data/protocol/dvrip_packet.dart';
import 'package:xmeye_local_pro/data/protocol/xiongmai_demuxer.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';

void main() {
  group('DvripCryptoUtils Tests', () {
    test('sofiaMd5 generates deterministic 8-char alphanumeric hash', () {
      final String hashEmpty = DvripCryptoUtils.sofiaMd5('');
      expect(hashEmpty.length, 8);
      expect(hashEmpty, 'tlJwpbo6');

      final String hashAdmin = DvripCryptoUtils.sofiaMd5('123456');
      expect(hashAdmin.length, 8);
    });

    test('parseLittleEndianHexIp converts NetWork.NetCommon hex IP', () {
      expect(
        DvripCryptoUtils.parseLittleEndianHexIp('0x0a00000a'),
        '10.0.0.10',
      );
      expect(
        DvripCryptoUtils.parseLittleEndianHexIp('0x0100000a'),
        '10.0.0.1',
      );
      expect(
        DvripCryptoUtils.parseLittleEndianHexIp('0x6401a8c0'),
        '192.168.1.100',
      );
    });

    test('decodePayloadString handles Latin-1 accented channel names', () {
      // "Terraço" in ISO-8859-1 / Latin-1 (0xE7 = 'ç') + \n\x00
      final Uint8List latin1Bytes = Uint8List.fromList(<int>[
        0x7B, 0x22, 0x63, 0x68, 0x22, 0x3A, 0x22,
        0x54, 0x65, 0x72, 0x72, 0x61, 0xE7, 0x6F,
        0x22, 0x7D, 0x0A, 0x00,
      ]);
      final Map<String, dynamic>? map =
          DvripCryptoUtils.tryParseJsonMap(latin1Bytes);
      expect(map, isNotNull);
      expect(map!['ch'], 'Terraço');
    });
  });

  group('DvripPacket & DvripStreamFramer Tests', () {
    test('packs and unpacks fragmented 20-byte DVRIP packets', () {
      final DvripPacket pkt1 = DvripPacket.fromJson(
        sessionId: 9,
        sequence: 1,
        messageId: 1000,
        body: const <String, dynamic>{'UserName': 'teste'},
      );
      final DvripPacket pkt2 = DvripPacket.fromJson(
        sessionId: 9,
        sequence: 2,
        messageId: 1020,
        body: const <String, dynamic>{'Name': 'SystemInfo'},
      );

      final Uint8List combined = Uint8List.fromList(
        <int>[...pkt1.toBytes(), ...pkt2.toBytes()],
      );

      final DvripStreamFramer framer = DvripStreamFramer();
      // Simula fragmentação TCP em dois pedaços
      final List<DvripPacket> firstHalf =
          framer.addChunk(Uint8List.sublistView(combined, 0, 15));
      expect(firstHalf, isEmpty);

      final List<DvripPacket> secondHalf =
          framer.addChunk(Uint8List.sublistView(combined, 15));
      expect(secondHalf.length, 2);
      expect(secondHalf[0].messageId, 1000);
      expect(secondHalf[0].sessionId, 9);
      expect(secondHalf[1].messageId, 1020);
      expect(secondHalf[1].sequence, 2);
    });
  });

  group('XiongmaiDemuxer Tests', () {
    test('strips 16B I-Frame and 8B P-Frame headers into clean Annex-B', () {
      // Monta um I-Frame (00 00 01 FC + 8 bytes meta + uint32 len=5 + 5 bytes NAL)
      final Uint8List iFrame = Uint8List.fromList(<int>[
        0x00, 0x00, 0x01, 0xFC,
        0x02, 0x19, 0xF0, 0x00,
        0x00, 0x00, 0x00, 0x00,
        0x05, 0x00, 0x00, 0x00, // len = 5
        0x00, 0x00, 0x00, 0x01, 0x67, // Annex-B SPS
      ]);
      // Monta um quadro de áudio (00 00 01 FA + 2 bytes meta + uint16 len=3 + 3 bytes audio)
      final Uint8List aFrame = Uint8List.fromList(<int>[
        0x00, 0x00, 0x01, 0xFA,
        0x0E, 0x02,
        0x03, 0x00, // len = 3
        0xAA, 0xBB, 0xCC,
      ]);
      // Monta um P-Frame (00 00 01 FD + uint32 len=5 + 5 bytes NAL)
      final Uint8List pFrame = Uint8List.fromList(<int>[
        0x00, 0x00, 0x01, 0xFD,
        0x05, 0x00, 0x00, 0x00, // len = 5
        0x00, 0x00, 0x00, 0x01, 0x41, // Annex-B P-slice
      ]);

      final XiongmaiDemuxer demuxer = XiongmaiDemuxer();
      final Uint8List annexB = demuxer.extractAnnexBVideo(
        Uint8List.fromList(<int>[...iFrame, ...aFrame, ...pFrame]),
      );

      expect(
        annexB,
        Uint8List.fromList(<int>[
          0x00, 0x00, 0x00, 0x01, 0x67,
          0x00, 0x00, 0x00, 0x01, 0x41,
        ]),
      );
    });
  });

  group('RtspUrlBuilder Tests', () {
    test('builds valid Xiongmai RTSP live stream URL', () {
      const DeviceEntity dev = DeviceEntity(
        id: '10.0.0.10_34567',
        name: 'NVR-Master',
        host: '10.0.0.10',
        username: 'teste',
        password: 'pwd',
      );
      final String url = RtspUrlBuilder.buildLiveUrl(
        device: dev,
        channelIndex: 0,
        quality: StreamQuality.sdExtra,
      );
      expect(
        url,
        'rtsp://10.0.0.10:554/user=teste&password=pwd&channel=1&stream=1.sdp?real_stream',
      );
    });
  });
}
