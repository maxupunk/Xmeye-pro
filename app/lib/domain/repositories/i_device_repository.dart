import '../../core/utils/result.dart';
import '../entities/app_settings_entity.dart';
import '../entities/device_entity.dart';

/// Contrato de persistência local de dispositivos e preferências (Princípio DIP - SOLID).
abstract interface class IDeviceRepository {
  Future<List<DeviceEntity>> loadDevices();
  Future<void> saveDevice(DeviceEntity device);
  Future<void> deleteDevice(String deviceId);
  Future<int> loadPreferredGridCount();
  Future<void> savePreferredGridCount(int count);
  Future<AppSettingsEntity> loadSettings();
  Future<void> saveSettings(AppSettingsEntity settings);
}

/// Contrato de busca de dispositivos na sub-rede local (UDP 34569).
abstract interface class ILanDiscoveryService {
  Future<Result<List<DiscoveredDevice>>> discoverDevices({
    Duration timeout = const Duration(milliseconds: 2200),
  });

  /// Identifica um único host (sem credenciais) para descobrir se é NVR, DVR
  /// ou câmera antes do login. Retorna `null` quando o host não responde.
  Future<Result<DiscoveredDevice?>> probeHost(
    String host, {
    Duration timeout = const Duration(milliseconds: 1500),
  });
}

/// Resultado de login e inspeção inicial de um dispositivo DVRIP.
class DvripSessionInfo {
  final int sessionId;
  final int channelCount;
  final String deviceType;
  final String serialNumber;
  final List<ChannelEntity> channels;

  const DvripSessionInfo({
    required this.sessionId,
    required this.channelCount,
    required this.deviceType,
    required this.serialNumber,
    required this.channels,
  });
}

