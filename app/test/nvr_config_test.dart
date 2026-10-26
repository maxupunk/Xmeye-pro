import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/core/utils/result.dart';
import 'package:xmeye_local_pro/data/network/dvrip_client.dart';
import 'package:xmeye_local_pro/domain/entities/nvr_config_entities.dart';
import 'package:xmeye_local_pro/domain/repositories/i_device_repository.dart';

void main() {
  group('NVR Configuration Entities Unit Tests', () {
    test('NvrSystemInfo desserializa e serializa corretamente', () {
      final Map<String, dynamic> raw = <String, dynamic>{
        'SerialNo': '58b1a8ddd4b006f0',
        'HardWare': 'NBD80N32RA-KL',
        'SoftWareVersion': 'V4.03.R11',
        'BuildTime': '2022-01-21 13:46:05',
        'VideoInChannel': 8,
        'DigChannel': 0,
        'TalkInChannel': 1,
        'DeviceType': 'HVR',
      };

      final NvrSystemInfo info = NvrSystemInfo.fromJson(raw);
      expect(info.serialNumber, '58b1a8ddd4b006f0');
      expect(info.hardware, 'NBD80N32RA-KL');
      expect(info.videoInChannels, 8);
      expect(info.totalChannels, 8);
      expect(info.deviceType, 'HVR');

      final Map<String, dynamic> json = info.toJson();
      expect(json['SerialNo'], '58b1a8ddd4b006f0');
      expect(json['VideoInChannel'], 8);
    });

    test('NvrChannelEncodeConfig manipula Main e Extra Stream com precisão', () {
      final Map<String, dynamic> raw = <String, dynamic>{
        'MainFormat': <String, dynamic>{
          'AudioEnable': true,
          'VideoEnable': true,
          'Video': <String, dynamic>{
            'BitRate': 2048,
            'BitRateControl': 'VBR',
            'Compression': 'H.264',
            'FPS': 15,
            'Quality': 4,
            'Resolution': '1080P',
          },
        },
        'ExtraFormat': <String, dynamic>{
          'AudioEnable': false,
          'VideoEnable': true,
          'Video': <String, dynamic>{
            'BitRate': 512,
            'BitRateControl': 'VBR',
            'Compression': 'H.264',
            'FPS': 12,
            'Quality': 3,
            'Resolution': 'D1',
          },
        },
      };

      final NvrChannelEncodeConfig config = NvrChannelEncodeConfig.fromJson(
        channel: 0,
        json: raw,
        smartH264: true,
      );

      expect(config.channel, 0);
      expect(config.mainFormat.resolution, '1080P');
      expect(config.mainFormat.fps, 15);
      expect(config.mainFormat.quality, 4);
      expect(config.mainFormat.qualityLabel, '4 - Boa');
      expect(config.mainFormat.audioEnable, isTrue);

      expect(config.extraFormat.resolution, 'D1');
      expect(config.extraFormat.fps, 12);
      expect(config.extraFormat.audioEnable, isFalse);
      expect(config.smartH264, isTrue);

      // Testa copyWith
      final NvrChannelEncodeConfig modified = config.copyWith(
        smartH264: false,
        mainFormat: config.mainFormat.copyWith(fps: 25, quality: 6),
      );
      expect(modified.smartH264, isFalse);
      expect(modified.mainFormat.fps, 25);
      expect(modified.mainFormat.quality, 6);
      expect(modified.mainFormat.qualityLabel, '6 - Excelente');
    });

    test('NvrMotionDetectConfig valida limites de sensibilidade e ações', () {
      final Map<String, dynamic> raw = <String, dynamic>{
        'Enable': true,
        'Level': 5,
        'EventHandler': <String, dynamic>{
          'RecordEnable': true,
          'SnapEnable': true,
          'VoiceEnable': false,
          'BeepEnable': false,
          'MessageEnable': true,
        },
      };

      final NvrMotionDetectConfig config = NvrMotionDetectConfig.fromJson(
        channel: 1,
        json: raw,
      );

      expect(config.channel, 1);
      expect(config.enabled, isTrue);
      expect(config.level, 5);
      expect(config.levelLabel, '5 - Alta');
      expect(config.recordEnable, isTrue);
      expect(config.snapEnable, isTrue);
      expect(config.buzzerEnable, isFalse);
      expect(config.messageEnable, isTrue);

      final Map<String, dynamic> output = config.toJson(<String, dynamic>{'OtherField': 123});
      expect(output['Enable'], isTrue);
      expect(output['Level'], 5);
      final Map<String, dynamic> handler = output['EventHandler'] as Map<String, dynamic>;
      expect(handler['OtherField'], 123);
      expect(handler['RecordEnable'], isTrue);
    });

    test('NvrRecordConfig decodifica e formata modos de gravação', () {
      final Map<String, dynamic> raw = <String, dynamic>{
        'RecordMode': 'ConfigRecord',
        'PacketLength': 60,
        'PreRecord': 20,
        'Redundancy': false,
      };

      final NvrRecordConfig config = NvrRecordConfig.fromJson(
        channel: 2,
        json: raw,
      );

      expect(config.channel, 2);
      expect(config.recordMode, NvrRecordMode.configRecord);
      expect(config.recordMode.label, 'Por Evento / Detecção de Movimento');
      expect(config.packetLengthMinutes, 60);
      expect(config.preRecordSeconds, 20);
      expect(config.redundancy, isFalse);

      final NvrRecordConfig updated = config.copyWith(
        recordMode: NvrRecordMode.manualRecord,
        packetLengthMinutes: 120,
      );
      expect(updated.recordMode, NvrRecordMode.manualRecord);
      expect(updated.recordMode.label, 'Contínua 24/7 (Sempre Gravar)');
      expect(updated.packetLengthMinutes, 120);
    });

    test('NvrStorageInfo calcula capacidades e porcentagens de disco com precisão', () {
      final List<dynamic> raw = <dynamic>[
        <String, dynamic>{
          'PlysicalNo': 1,
          'PartNumber': 1,
          'Partition': <dynamic>[
            <String, dynamic>{
              'DirverType': 0,
              'IsCurrent': true,
              'LogicSerialNo': 1,
              'TotalSpace': '0x000E8E0D', // 953869 MB = ~931.5 GB
              'RemainSpace': '0x00000000',
              'OldStartTime': '2026-10-16 19:58:49',
              'NewEndTime': '2026-10-26 12:11:58',
              'Status': 0,
            },
          ],
        },
      ];

      final NvrStorageInfo info = NvrStorageInfo.fromJson(raw);
      expect(info.partitions.length, 1);
      final NvrStoragePartition p = info.partitions.first;
      expect(p.totalSpaceMb, 953869);
      expect(p.remainSpaceMb, 0);
      expect(p.totalFormatted, contains('GB'));
      expect(p.usedPercent, 100.0);
      expect(p.oldStartTime, '2026-10-16 19:58:49');
    });

    test('NvrNetworkConfig converte IP Hexadecimal e decimal de forma bidirecional', () {
      final Map<String, dynamic> raw = <String, dynamic>{
        'HostName': 'NVR-Master',
        'HostIP': '0x0A00000A', // 10.0.0.10
        'Submask': '0x00FFFFFF', // 255.255.255.0
        'GateWay': '0x0100000A', // 10.0.0.1
        'TCPPort': 34567,
        'HttpPort': 80,
        'SSLPort': 8443,
        'MAC': '00:12:00:00:00:03',
        'TransferPlan': 'Quality',
        'UseHSDownLoad': true,
      };

      final NvrNetworkConfig net = NvrNetworkConfig.fromJson(raw);
      expect(net.hostName, 'NVR-Master');
      expect(net.hostIp, '10.0.0.10');
      expect(net.submask, '255.255.255.0');
      expect(net.gateway, '10.0.0.1');
      expect(net.tcpPort, 34567);
      expect(net.mac, '00:12:00:00:00:03');

      final Map<String, dynamic> json = net.toJson();
      expect(json['HostIP'], '0x0A00000A');
      expect(json['Submask'], '0x00FFFFFF');
      expect(json['GateWay'], '0x0100000A');
    });

    test('NvrStorageInfo processa múltiplos discos físicos e identifica baias não formatadas', () {
      final List<dynamic> raw = <dynamic>[
        <String, dynamic>{
          'PlysicalNo': 0,
          'PartNumber': 0,
          'Partition': <dynamic>[
            <String, dynamic>{
              'DirverType': 0,
              'IsCurrent': false,
              'LogicSerialNo': 0,
              'TotalSpace': '0x00000000',
              'RemainSpace': '0x00000000',
              'OldStartTime': '0000-00-00 00:00:00',
              'NewEndTime': '0000-00-00 00:00:00',
              'Status': 0,
            },
          ],
        },
        <String, dynamic>{
          'PlysicalNo': 1,
          'PartNumber': 1,
          'Partition': <dynamic>[
            <String, dynamic>{
              'DirverType': 0,
              'IsCurrent': true,
              'LogicSerialNo': 1,
              'TotalSpace': '0x000E8E0D', // 953869 MB = ~931.5 GB
              'RemainSpace': '0x00000000',
              'OldStartTime': '2026-10-16 19:58:49',
              'NewEndTime': '2026-10-26 12:11:58',
              'Status': 0,
            },
          ],
        },
      ];

      final NvrStorageInfo info = NvrStorageInfo.fromJson(raw);
      expect(info.diskCount, 2);
      expect(info.disks.length, 2);
      expect(info.mountedDiskCount, 1);

      // Disco 0 (Baia 0 - Não formatado)
      final NvrPhysicalDisk disk0 = info.disks[0];
      expect(disk0.physicalNo, 0);
      expect(disk0.isMounted, isFalse);
      expect(disk0.isCurrent, isFalse);
      expect(disk0.statusDescription, 'Não Formatado ou Sem Mídia');
      expect(disk0.totalSpaceMb, 0);

      // Disco 1 (Baia 1 - Montado e Gravando)
      final NvrPhysicalDisk disk1 = info.disks[1];
      expect(disk1.physicalNo, 1);
      expect(disk1.isMounted, isTrue);
      expect(disk1.isCurrent, isTrue);
      expect(disk1.statusDescription, 'Gravando (Ativo)');
      expect(disk1.totalSpaceMb, 953869);
      expect(disk1.totalFormatted, contains('GB'));

      // Total acumulado
      expect(info.totalMb, 953869);
      expect(info.partitions.length, 2);
    });

    test('NvrGeneralConfig valida padrões NTSC/PAL e política de disco', () {
      final Map<String, dynamic> general = <String, dynamic>{
        'MachineName': 'LocalHost',
        'OverWrite': 'OverWrite',
        'AutoLogout': 0,
      };
      final Map<String, dynamic> location = <String, dynamic>{
        'VideoFormat': 'NTSC',
        'DateFormat': 'YYMMDD',
        'DateSeparator': '-',
      };

      final NvrGeneralConfig gen = NvrGeneralConfig.fromJson(
        general: general,
        location: location,
      );

      expect(gen.machineName, 'LocalHost');
      expect(gen.isOverWriteEnabled, isTrue);
      expect(gen.videoFormat, 'NTSC');
      expect(gen.dateFormat, 'YYMMDD');
      expect(gen.dateSeparator, '-');
    });
  });

  test('Live NVR Integration Test quando XMEYE_TEST_HOST estiver definido', () async {
    final String? host = Platform.environment['XMEYE_TEST_HOST'];
    final String? user = Platform.environment['XMEYE_TEST_USER'];
    final String? pass = Platform.environment['XMEYE_TEST_PASS'];

    if (host == null || user == null || pass == null || pass.isEmpty) {
      return;
    }

    final DvripClient client = DvripClient(host: host, port: 34567, timeout: const Duration(seconds: 5));
    final Result<DvripSessionInfo> loginRes = await client.loginAndFetchInfo(username: user, password: pass);
    expect(loginRes.isSuccess, isTrue);

    final Result<NvrSystemInfo> sysRes = await client.fetchNvrSystemInfo();
    expect(sysRes.isSuccess, isTrue);

    final Result<NvrStorageInfo> storageRes = await client.fetchStorageInfo();
    expect(storageRes.isSuccess, isTrue);

    final Result<NvrNetworkConfig> netRes = await client.fetchNetworkConfig();
    expect(netRes.isSuccess, isTrue);

    final Result<String> timeRes = await client.fetchDeviceTime();
    expect(timeRes.isSuccess, isTrue);

    await client.close();
  });
}
