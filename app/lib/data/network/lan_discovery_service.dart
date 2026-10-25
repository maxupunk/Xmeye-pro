import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/result.dart';
import '../../core/utils/sofia_md5.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';
import '../protocol/dvrip_packet.dart';

/// Implementação da busca automática de dispositivos na LAN via broadcast UDP
/// na porta `34569` (`msg_id = 1530 -> 1531`, comando `NetWork.NetCommon`).
/// Nota técnica importante: NVRs e IPCs Xiongmai respondem com broadcast UDP
/// para a porta de destino `34569`, portanto o socket local deve fazer bind na porta `34569`.
class LanDiscoveryService implements ILanDiscoveryService {
  static const int discoveryPort = 34569;
  static const int searchReqMsgId = 1530;
  static const int searchRespMsgId = 1531;

  @override
  Future<Result<List<DiscoveredDevice>>> discoverDevices({
    Duration timeout = const Duration(milliseconds: 2200),
  }) async {
    final List<RawDatagramSocket> sockets = <RawDatagramSocket>[];
    final Map<String, DiscoveredDevice> foundByIp =
        <String, DiscoveredDevice>{};

    try {
      final Uint8List requestBytes = DvripPacket(
        sessionId: 0,
        sequence: 0,
        messageId: searchReqMsgId,
        payload: Uint8List(0),
      ).toBytes();

      // Bind principal em 0.0.0.0:34569 para receber respostas broadcast dos NVRs/IPCs
      try {
        final RawDatagramSocket listenerSock = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          discoveryPort,
          reuseAddress: true,
        );
        listenerSock.broadcastEnabled = true;
        sockets.add(listenerSock);
        listenerSock.listen((RawSocketEvent event) {
          if (event != RawSocketEvent.read) {
            return;
          }
          Datagram? dg;
          while ((dg = listenerSock.receive()) != null) {
            _processDatagram(dg!, foundByIp);
          }
        });
        listenerSock.send(
          requestBytes,
          InternetAddress('255.255.255.255'),
          discoveryPort,
        );
      } catch (_) {}

      // Também envia por cada interface IPv4 ativa para cobrir múltiplas NICs no Windows
      try {
        final List<NetworkInterface> interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLoopback: false,
        );
        for (final NetworkInterface iface in interfaces) {
          for (final InternetAddress addr in iface.addresses) {
            if (addr.isLoopback) {
              continue;
            }
            try {
              final RawDatagramSocket ifaceSock =
                  await RawDatagramSocket.bind(
                    addr,
                    discoveryPort,
                    reuseAddress: true,
                  );
              ifaceSock.broadcastEnabled = true;
              sockets.add(ifaceSock);
              ifaceSock.listen((RawSocketEvent event) {
                if (event != RawSocketEvent.read) {
                  return;
                }
                Datagram? dg;
                while ((dg = ifaceSock.receive()) != null) {
                  _processDatagram(dg!, foundByIp);
                }
              });

              final List<String> parts = addr.address.split('.');
              if (parts.length == 4) {
                ifaceSock.send(
                  requestBytes,
                  InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'),
                  discoveryPort,
                );
              }
              ifaceSock.send(
                requestBytes,
                InternetAddress('255.255.255.255'),
                discoveryPort,
              );
            } catch (_) {}
          }
        }
      } catch (_) {}

      await Future<void>.delayed(timeout);

      final List<DiscoveredDevice> sorted = foundByIp.values.toList()
        ..sort((DiscoveredDevice a, DiscoveredDevice b) {
          final int cmpCh = b.channelCount.compareTo(a.channelCount);
          if (cmpCh != 0) {
            return cmpCh;
          }
          return a.hostIp.compareTo(b.hostIp);
        });

      return Success<List<DiscoveredDevice>>(sorted);
    } catch (e) {
      return Failure<List<DiscoveredDevice>>(
        'Falha na busca de rede local (UDP 34569): $e',
        e,
      );
    } finally {
      for (final RawDatagramSocket s in sockets) {
        try {
          s.close();
        } catch (_) {}
      }
    }
  }

  static void _processDatagram(
    Datagram dg,
    Map<String, DiscoveredDevice> foundByIp,
  ) {
    if (dg.data.length <= DvripPacket.headerSize) {
      return;
    }
    final ByteData header =
        ByteData.sublistView(dg.data, 0, DvripPacket.headerSize);
    final int magic = header.getUint8(0);
    final int msgId = header.getUint16(14, Endian.little);
    if (magic != DvripPacket.magicByte || msgId != searchRespMsgId) {
      return;
    }

    final Uint8List payload =
        Uint8List.sublistView(dg.data, DvripPacket.headerSize);
    final Map<String, dynamic>? json =
        DvripCryptoUtils.tryParseJsonMap(payload);
    final Object? netCommonObj = json?['NetWork.NetCommon'];
    if (netCommonObj is! Map<String, dynamic>) {
      return;
    }

    final String rawHexIp = netCommonObj['HostIP'] is String
        ? netCommonObj['HostIP'] as String
        : '';
    final String parsedIp =
        DvripCryptoUtils.parseLittleEndianHexIp(rawHexIp);
    final String effectiveIp =
        parsedIp.isNotEmpty ? parsedIp : dg.address.address;

    final String hostName = netCommonObj['HostName'] is String
        ? (netCommonObj['HostName'] as String).trim()
        : 'Dispositivo XM';
    final int tcpPort = netCommonObj['TCPPort'] is int
        ? netCommonObj['TCPPort'] as int
        : 34567;
    final int httpPort = netCommonObj['HttpPort'] is int
        ? netCommonObj['HttpPort'] as int
        : 80;
    final String mac = netCommonObj['MAC'] is String
        ? netCommonObj['MAC'] as String
        : '';
    final String sn = netCommonObj['SN'] is String
        ? netCommonObj['SN'] as String
        : '';
    final int channelNum = _parseChannelCount(netCommonObj['ChannelNum']);

    foundByIp[effectiveIp] = DiscoveredDevice(
      hostIp: effectiveIp,
      hostName: hostName.isEmpty ? 'XMEye ($effectiveIp)' : hostName,
      tcpPort: tcpPort,
      httpPort: httpPort,
      macAddress: mac,
      serialNumber: sn,
      channelCount: channelNum,
    );
  }

  static int _parseChannelCount(Object? raw) {
    if (raw is int) {
      return raw > 0 ? raw : 1;
    }
    if (raw is String) {
      final String trimmed = raw.trim();
      int? parsed;
      if (trimmed.toLowerCase().startsWith('0x')) {
        parsed = int.tryParse(trimmed.substring(2), radix: 16);
      } else {
        parsed = int.tryParse(trimmed) ?? int.tryParse(trimmed, radix: 16);
      }
      if (parsed != null && parsed > 0) {
        return parsed;
      }
    }
    return 1;
  }
}
