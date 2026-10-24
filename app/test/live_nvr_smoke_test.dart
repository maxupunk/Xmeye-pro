import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/core/utils/result.dart';
import 'package:xmeye_local_pro/data/network/dvrip_client.dart';
import 'package:xmeye_local_pro/data/network/lan_discovery_service.dart';
import 'package:xmeye_local_pro/data/network/rtsp_url_builder.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';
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
      expect(urlH264.dataOrNull, endsWith('.h264'));
      expect(proxyH264.bytesReceived, greaterThan(1000));
      await proxyH264.stop();

      final LiveChannelProxy proxyHevc = LiveChannelProxy();
      final Result<String> urlHevc = await proxyHevc.start(
        device: device,
        channelIndex: 3,
        quality: StreamQuality.sdExtra,
      );
      expect(urlHevc.isSuccess, isTrue, reason: urlHevc.errorOrNull);
      expect(urlHevc.dataOrNull, endsWith('.hevc'));
      expect(proxyHevc.bytesReceived, greaterThan(1000));
      await proxyHevc.stop();
    },
  );
}
