import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/core/utils/result.dart';
import 'package:xmeye_local_pro/data/network/dvrip_client.dart';
import 'package:xmeye_local_pro/data/network/lan_discovery_service.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';
import 'package:xmeye_local_pro/domain/repositories/i_device_repository.dart';

void main() {
  test(
    'Live LAN discovery and DVRIP login against NVR when XMEYE_TEST_PASS is set',
    () async {
      final String? host = Platform.environment['XMEYE_TEST_HOST'];
      final String? user = Platform.environment['XMEYE_TEST_USER'];
      final String? pass = Platform.environment['XMEYE_TEST_PASS'];

      if (host == null || user == null || pass == null || pass.isEmpty) {
        return;
      }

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

      final Result<List<RecordingSegment>> recs = await client.queryRecordings(
        channel: 0,
        date: DateTime.now(),
      );
      expect(recs.isSuccess, isTrue);
      expect(recs.dataOrNull, isNotEmpty);

      await client.close();
    },
  );
}
