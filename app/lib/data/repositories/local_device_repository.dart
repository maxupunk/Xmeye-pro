import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/result.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';

/// Persistência local de dispositivos e snapshots usando `SharedPreferences` e `path_provider`.
class LocalDeviceRepository implements IDeviceRepository {
  static const String _devicesPrefsKey = 'xmeye_local_devices_v1';
  static const String _gridCountPrefsKey = 'xmeye_local_grid_count_v1';
  static const String _settingsPrefsKey = 'xmeye_local_settings_v1';

  @override
  Future<List<DeviceEntity>> loadDevices() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? rawJson = prefs.getString(_devicesPrefsKey);
      if (rawJson == null || rawJson.trim().isEmpty) {
        return <DeviceEntity>[];
      }
      final Object? decoded = jsonDecode(rawJson);
      if (decoded is! List) {
        return <DeviceEntity>[];
      }
      final List<DeviceEntity> list = <DeviceEntity>[];
      for (final Object? item in decoded) {
        if (item is Map<String, dynamic>) {
          list.add(DeviceEntity.fromJson(item));
        }
      }
      return list;
    } catch (_) {
      return <DeviceEntity>[];
    }
  }

  @override
  Future<void> saveDevice(DeviceEntity device) async {
    try {
      final List<DeviceEntity> current = await loadDevices();
      final int existingIndex =
          current.indexWhere((DeviceEntity d) => d.id == device.id);
      if (existingIndex >= 0) {
        current[existingIndex] = device;
      } else {
        current.add(device);
      }
      await _persistList(current);
    } catch (_) {}
  }

  @override
  Future<void> deleteDevice(String deviceId) async {
    try {
      final List<DeviceEntity> current = await loadDevices();
      current.removeWhere((DeviceEntity d) => d.id == deviceId);
      await _persistList(current);
    } catch (_) {}
  }

  @override
  Future<int> loadPreferredGridCount() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final int count = prefs.getInt(_gridCountPrefsKey) ?? 4;
      if (count == 1 || count == 4 || count == 9 || count == 16) {
        return count;
      }
      return 4;
    } catch (_) {
      return 4;
    }
  }

  @override
  Future<void> savePreferredGridCount(int count) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_gridCountPrefsKey, count);
      // Mantém sincronizado com as configurações gerais
      final AppSettingsEntity currentSettings = await loadSettings();
      await saveSettings(currentSettings.copyWith(defaultGridCount: count));
    } catch (_) {}
  }

  @override
  Future<AppSettingsEntity> loadSettings() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? rawJson = prefs.getString(_settingsPrefsKey);
      if (rawJson == null || rawJson.trim().isEmpty) {
        // Se ainda não salvou settings completo mas salvou o gridCount antigo:
        final int oldGrid = prefs.getInt(_gridCountPrefsKey) ?? 4;
        return AppSettingsEntity(defaultGridCount: oldGrid);
      }
      final Object? decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        return AppSettingsEntity.fromJson(decoded);
      }
      return const AppSettingsEntity();
    } catch (_) {
      return const AppSettingsEntity();
    }
  }

  @override
  Future<void> saveSettings(AppSettingsEntity settings) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(_settingsPrefsKey, jsonEncode(settings.toJson()));
      await prefs.setInt(_gridCountPrefsKey, settings.defaultGridCount);
    } catch (_) {}
  }

  Future<void> _persistList(List<DeviceEntity> devices) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String rawJson = jsonEncode(
      devices.map((DeviceEntity d) => d.toJson()).toList(),
    );
    await prefs.setString(_devicesPrefsKey, rawJson);
  }

  /// Diretório local onde fotos capturadas (Snapshots) do NVR são salvas.
  Future<Directory> getSnapshotsDirectory() async {
    final Directory baseDir = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(
      '${baseDir.path}${Platform.pathSeparator}XMEyeLocalSnapshots',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Salva uma imagem PNG capturada do vídeo no álbum local.
  Future<Result<File>> saveSnapshotBytes({
    required String deviceName,
    required int channelNumber,
    required Uint8List pngBytes,
  }) async {
    try {
      final Directory dir = await getSnapshotsDirectory();
      final DateTime now = DateTime.now();
      final String sanitized =
          deviceName.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final String timestamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      final File file = File(
        '${dir.path}${Platform.pathSeparator}${sanitized}_CH${channelNumber}_$timestamp.png',
      );
      await file.writeAsBytes(pngBytes, flush: true);
      return Success<File>(file);
    } catch (e) {
      return Failure<File>('Não foi possível salvar a captura: $e', e);
    }
  }

  /// Lista todas as fotos salvas no álbum local em ordem decrescente de data.
  Future<List<File>> listSnapshots() async {
    try {
      final Directory dir = await getSnapshotsDirectory();
      final List<FileSystemEntity> entities = await dir.list().toList();
      final List<File> files = entities
          .whereType<File>()
          .where((File f) => f.path.toLowerCase().endsWith('.png'))
          .toList();

      final List<({File file, DateTime modified})> withDates =
          <({File file, DateTime modified})>[];
      for (final File f in files) {
        try {
          withDates.add((file: f, modified: f.lastModifiedSync()));
        } catch (_) {
          withDates.add(
            (file: f, modified: DateTime.fromMillisecondsSinceEpoch(0)),
          );
        }
      }

      withDates.sort(
        (
          ({File file, DateTime modified}) a,
          ({File file, DateTime modified}) b,
        ) => b.modified.compareTo(a.modified),
      );

      return withDates.map((item) => item.file).toList();
    } catch (_) {
      return <File>[];
    }
  }

  /// Remove todas as fotos do álbum local (limpeza de armazenamento).
  Future<int> clearSnapshots() async {
    try {
      final Directory dir = await getSnapshotsDirectory();
      final List<FileSystemEntity> entities = await dir.list().toList();
      int deleted = 0;
      for (final FileSystemEntity entity in entities) {
        if (entity is File && entity.path.toLowerCase().endsWith('.png')) {
          try {
            await entity.delete();
            deleted++;
          } catch (_) {}
        }
      }
      return deleted;
    } catch (_) {
      return 0;
    }
  }
}

