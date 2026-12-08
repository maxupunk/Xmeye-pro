import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/core/utils/result.dart';
import 'package:xmeye_local_pro/data/network/dvrip_client.dart';
import 'package:xmeye_local_pro/data/network/dvrip_remote_channel_service.dart';
import 'package:xmeye_local_pro/data/network/dvrip_user_service.dart';
import 'package:xmeye_local_pro/data/network/lan_discovery_service.dart';
import 'package:xmeye_local_pro/data/network/rtsp_url_builder.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';
import 'package:xmeye_local_pro/domain/entities/device_user_entities.dart';
import 'package:xmeye_local_pro/domain/entities/remote_camera_entity.dart';
import 'package:xmeye_local_pro/domain/repositories/i_device_repository.dart';

void main() {
  test(
    'Live LAN discovery, DVRIP login, and OPMonitor H.264/HEVC proxy against NVR when XMEYE_TEST_PASS is set',
    () async {
      final String? host = Platform.environment['XMEYE_TEST_HOST'];
      final String? user = Platform.environment['XMEYE_TEST_USER'];
      final String? pass = Platform.environment['XMEYE_TEST_PASS'];

      if (host == null || user == null || pass == null || pass.isEmpty) {
        return;
      }

      // 1. Verifica que senha errada (Ret=205) é rejeitada explicitamente
      final DvripClient badClient = DvripClient(host: host, port: 34567);
      final Result<DvripSessionInfo> badRes =
          await badClient.loginAndFetchInfo(
            username: 'admin',
            password: 'wrong_password_123',
          );
      expect(badRes.isFailure, isTrue);
      await badClient.close();

      // 2. Descoberta LAN UDP 34569
      final LanDiscoveryService discovery = LanDiscoveryService();
      final Result<List<DiscoveredDevice>> discRes =
          await discovery.discoverDevices(
            timeout: const Duration(milliseconds: 1500),
          );
      expect(discRes.isSuccess, isTrue);
      expect(
        discRes.dataOrNull!.any((DiscoveredDevice d) => d.hostIp == host),
        isTrue,
      );

      // 3. Login com credenciais válidas e verificação dos 8 canais reais
      final DvripClient client = DvripClient(host: host, port: 34567);
      final Result<DvripSessionInfo> loginRes = await client.loginAndFetchInfo(
        username: user,
        password: pass,
      );
      expect(loginRes.isSuccess, isTrue, reason: loginRes.errorOrNull);

      final DvripSessionInfo info = loginRes.dataOrNull!;
      expect(info.channelCount, 8);
      expect(info.channels.first.name, 'Casa fachada');
      expect(
        info.channels.any((ChannelEntity c) => c.name == 'Terraço'),
        isTrue,
      );
      await client.close();

      // 4. Testa LiveChannelProxy (OPMonitor 1413/1410/1412) em canal H.264 (CH 0) e HEVC (CH 3)
      final DeviceEntity device = DeviceEntity(
        id: '${host}_34567',
        name: 'NVR-Master',
        host: host,
        username: user,
        password: pass,
        channelCount: info.channelCount,
        channels: info.channels,
      );

      final LiveChannelProxy proxyH264 = LiveChannelProxy();
      final Result<String> urlH264 = await proxyH264.start(
        device: device,
        channelIndex: 0,
        quality: StreamQuality.sdExtra,
      );
      expect(urlH264.isSuccess, isTrue, reason: urlH264.errorOrNull);
      expect(urlH264.dataOrNull, endsWith('.ts'));
      expect(proxyH264.bytesReceived, greaterThan(1000));
      await proxyH264.stop();

      final LiveChannelProxy proxyHevc = LiveChannelProxy();
      final Result<String> urlHevc = await proxyHevc.start(
        device: device,
        channelIndex: 3,
        quality: StreamQuality.sdExtra,
      );
      expect(urlHevc.isSuccess, isTrue, reason: urlHevc.errorOrNull);
      expect(urlHevc.dataOrNull, endsWith('.ts'));
      expect(proxyHevc.bytesReceived, greaterThan(1000));
      await proxyHevc.stop();
    },
  );
  test(
    'Live probeHost identifica o tipo do dispositivo sem credenciais quando XMEYE_PROBE_HOST está definido',
    () async {
      final String? host = Platform.environment['XMEYE_PROBE_HOST'];
      if (host == null || host.isEmpty) {
        return;
      }
      final Result<DiscoveredDevice?> res =
          await LanDiscoveryService().probeHost(host);
      expect(res.isSuccess, isTrue, reason: res.errorOrNull);
      final DiscoveredDevice? d = res.dataOrNull;
      expect(d, isNotNull, reason: 'O host $host não respondeu à sondagem UDP 34569');
      // ignore: avoid_print
      print('probeHost($host): ${d!.kind.label}, ${d.channelCount} canal(is), '
          'SN=${d.serialNumber}, nome=${d.hostName}');
    },
  );

  test(
    'Live usuários e câmeras remotas (somente leitura) quando XMEYE_TEST_PASS está definido',
    () async {
      final String? host = Platform.environment['XMEYE_TEST_HOST'];
      final String? user = Platform.environment['XMEYE_TEST_USER'];
      final String? pass = Platform.environment['XMEYE_TEST_PASS'];
      if (host == null || user == null || pass == null || pass.isEmpty) {
        return;
      }
      final DvripClient client = DvripClient(host: host, port: 34567);
      final Result<DvripSessionInfo> login =
          await client.loginAndFetchInfo(username: user, password: pass);
      expect(login.isSuccess, isTrue, reason: login.errorOrNull);

      final DvripUserService users = DvripUserService(client);
      final Result<List<DeviceUser>> usersRes = await users.fetchUsers();
      expect(usersRes.isSuccess, isTrue, reason: usersRes.errorOrNull);
      expect(
        usersRes.dataOrNull!.any((DeviceUser u) => u.name == user),
        isTrue,
      );
      final Result<List<DeviceUserGroup>> groupsRes = await users.fetchGroups();
      expect(groupsRes.isSuccess, isTrue, reason: groupsRes.errorOrNull);

      if (login.dataOrNull!.channelCount > 1) {
        final Result<Map<int, RemoteCameraInfo>> cams =
            await DvripRemoteChannelService(client).fetchAllRemoteCameras();
        expect(cams.isSuccess, isTrue, reason: cams.errorOrNull);
        // ignore: avoid_print
        print('Câmeras IP: ${cams.dataOrNull!.map((int k, RemoteCameraInfo v) => MapEntry<int, String>(k, v.endpoint))}');
      }
      await client.close();
    },
  );
}
