import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/core/utils/result.dart';
import 'package:xmeye_local_pro/data/network/dvrip_remote_channel_service.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';
import 'package:xmeye_local_pro/domain/entities/device_user_entities.dart';
import 'package:xmeye_local_pro/domain/entities/remote_camera_entity.dart';
import 'package:xmeye_local_pro/presentation/screens/nvr_settings_screen.dart';

void main() {
  group('DeviceKind.resolve', () {
    test('IPC explícito é câmera mesmo com vários canais (lente dupla)', () {
      expect(
        DeviceKind.resolve(deviceType: 'IPC', channelCount: 2),
        DeviceKind.camera,
      );
    });

    test('DVR/HVR/XVR são classificados como DVR', () {
      for (final String t in <String>['DVR', 'HVR', 'xvr']) {
        expect(
          DeviceKind.resolve(deviceType: t, channelCount: 4),
          DeviceKind.dvr,
        );
      }
    });

    test('NVR (ou tipo ausente) depende da quantidade de canais', () {
      expect(
        DeviceKind.resolve(deviceType: 'NVR', channelCount: 8),
        DeviceKind.nvr,
      );
      expect(
        DeviceKind.resolve(deviceType: 'NVR', channelCount: 1),
        DeviceKind.camera,
      );
      expect(
        DeviceKind.resolve(deviceType: '', channelCount: 16),
        DeviceKind.nvr,
      );
    });

    test('dispositivo da busca LAN usa a quantidade de canais', () {
      const DiscoveredDevice cam = DiscoveredDevice(
        hostIp: '10.0.0.5',
        hostName: 'cam',
        tcpPort: 34567,
        httpPort: 80,
        macAddress: '',
        serialNumber: '',
        channelCount: 1,
      );
      expect(cam.kind, DeviceKind.camera);
    });

    test('textos de configuração variam por tipo', () {
      expect(DeviceKind.nvr.settingsShortLabel, 'Config NVR');
      expect(DeviceKind.camera.settingsShortLabel, 'Config Câmera');
      expect(formatChannelCount(1), '1 canal');
      expect(formatChannelCount(8), '8 canais');
    });
  });

  group('Seções de configuração por escopo', () {
    const DeviceEntity nvr = DeviceEntity(
      id: 'n',
      name: 'NVR',
      host: '10.0.0.10',
      deviceType: 'NVR',
      channelCount: 8,
    );
    const DeviceEntity ipc = DeviceEntity(
      id: 'c',
      name: 'Câmera',
      host: '10.0.0.20',
      deviceType: 'IPC',
    );

    test('gravador: menu do dispositivo sem abas por canal, com Câmeras e Usuários', () {
      final List<DeviceSettingsSection> s = NvrSettingsScreen.sectionsFor(
        nvr,
        isChannelScope: false,
      );
      expect(s, contains(DeviceSettingsSection.cameras));
      expect(s, contains(DeviceSettingsSection.users));
      expect(s.where((DeviceSettingsSection x) => x.isPerChannel), isEmpty);
    });

    test('câmera do canal: apenas dados da câmera e do canal', () {
      final List<DeviceSettingsSection> s = NvrSettingsScreen.sectionsFor(
        nvr,
        isChannelScope: true,
      );
      expect(s.first, DeviceSettingsSection.camera);
      expect(s.every((DeviceSettingsSection x) => x.isPerChannel), isTrue);
    });

    test('câmera avulsa: vídeo, movimento, gravação e usuários', () {
      final List<DeviceSettingsSection> s = NvrSettingsScreen.sectionsFor(
        ipc,
        isChannelScope: false,
      );
      expect(
        s,
        containsAll(<DeviceSettingsSection>[
          DeviceSettingsSection.encode,
          DeviceSettingsSection.users,
        ]),
      );
      expect(s, isNot(contains(DeviceSettingsSection.cameras)));
    });
  });

  group('Entidades de usuários', () {
    test('DeviceUser.fromJson lê campos e preserva o JSON original', () {
      final DeviceUser u = DeviceUser.fromJson(<String, dynamic>{
        'Name': 'admin',
        'Group': 'admin',
        'Memo': 'admin',
        'Reserved': true,
        'Sharable': true,
        'AuthorityList': <Object>['ShutDown', 'Monitor_01', 5],
        'Password': 'tlJwpbo6',
      });
      expect(u.name, 'admin');
      expect(u.isReserved, isTrue);
      expect(u.authorities, <String>['ShutDown', 'Monitor_01']);
      expect(u.raw['Password'], 'tlJwpbo6');
    });

    test('nomes amigáveis de grupos padrão', () {
      expect(const DeviceUserGroup(name: 'admin').displayName, 'Administrador');
      expect(const DeviceUserGroup(name: 'user').displayName, 'Usuário');
      expect(const DeviceUserGroup(name: 'operador').displayName, 'operador');
    });
  });

  group('RemoteCameraInfo', () {
    test('sem IP não é considerada câmera vinculada', () {
      expect(const RemoteCameraInfo(channel: 0).hasCamera, isFalse);
      expect(
        const RemoteCameraInfo(channel: 0, ipAddress: '0.0.0.0').hasCamera,
        isFalse,
      );
      const RemoteCameraInfo cam = RemoteCameraInfo(
        channel: 1,
        ipAddress: '10.0.0.30',
        port: 34567,
      );
      expect(cam.hasCamera, isTrue);
      expect(cam.endpoint, '10.0.0.30:34567');
    });
  });

  group('Result.map', () {
    test('transforma sucesso e preserva falha', () {
      expect(const Success<int>(2).map((int v) => v * 2).dataOrNull, 4);
      final Result<String> f = const Failure<int>('erro')
          .map((int v) => v.toString());
      expect(f.errorOrNull, 'erro');
    });
  });

  group('DvripRemoteChannelService.parseCameras (formatos reais de HVR)', () {
    test('V3: IP pontilhado, canal habilitado mesmo com decodificador Enable=false', () {
      final Map<int, RemoteCameraInfo> cams =
          DvripRemoteChannelService.parseCameras(<Object>[
            <String, Object>{
              'ConnType': 'SINGLE',
              'Enable': true,
              'Decoder': <Object>[
                <String, Object>{
                  'ConfName': 'chConfig1',
                  'DevType': 'IPC',
                  'Enable': false,
                  'IPAddress': '10.0.0.231',
                  'Port': 34567,
                  'Protocol': 'TCP',
                  'StreamType': 'MAIN',
                  'UserName': 'admin',
                },
              ],
            },
            <String, Object>{
              'Enable': true,
              'Decoder': <Object>[
                <String, Object>{
                  'Enable': true,
                  'IPAddress': '10.0.0.193',
                  'Port': 5000,
                  'Protocol': 'ONVIF',
                  'MacAddr': '00:12:00:00:00:02',
                },
              ],
            },
          ]);
      expect(cams[0]!.endpoint, '10.0.0.231:34567');
      expect(cams[0]!.isEnabled, isTrue);
      expect(cams[0]!.streamLabel, 'Principal (HD)');
      expect(cams[1]!.protocol, 'ONVIF');
      expect(cams[1]!.macAddress, '00:12:00:00:00:02');
    });

    test(
      'formato legado ignora valores de fábrica desabilitados e aceita IP hex',
      () {
        final Map<int, RemoteCameraInfo> cams =
            DvripRemoteChannelService.parseCameras(<Object>[
              <String, Object>{
                'Enable': false,
                'IPAddress': '192.168.0.10',
                'Port': 34567,
              },
              <String, Object>{
                'Enable': true,
                'IPAddress': '0x1400000a',
                'Port': 34567,
              },
            ], isLegacyFormat: true);
        expect(cams.containsKey(0), isFalse);
        expect(cams[1]!.ipAddress, '10.0.0.20');
      },
    );
  });
}
