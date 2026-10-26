import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/entities/nvr_config_entities.dart';
import '../../domain/repositories/i_device_repository.dart';

/// Tela completa de gerenciamento e configurações remotas do NVR / DVR / IPC via protocolo DVRIP.
/// Baseado no menu de configurações oficial do XMeye Pro (`DevMenuSettingActivity`).
class NvrSettingsScreen extends StatefulWidget {
  final DeviceEntity device;
  final IDeviceRepository repository;
  final int initialTabIndex;
  final int initialChannelIndex;

  const NvrSettingsScreen({
    super.key,
    required this.device,
    required this.repository,
    this.initialTabIndex = 0,
    this.initialChannelIndex = 0,
  });

  @override
  State<NvrSettingsScreen> createState() => _NvrSettingsScreenState();
}

class _NvrSettingsScreenState extends State<NvrSettingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late DvripClient _client;

  bool _isConnecting = true;
  bool _isConnected = false;
  String? _errorMessage;

  // Estado de canal selecionado para as abas por-canal (Encode, Motion, Record)
  late int _selectedChannel;

  // Dados carregados do NVR
  NvrSystemInfo? _systemInfo;
  NvrGeneralConfig? _generalConfig;
  NvrStorageInfo? _storageInfo;
  NvrNetworkConfig? _networkConfig;
  String? _deviceClockTime;
  List<String> _channelTitles = <String>[];

  // Configurações por canal
  final Map<int, NvrChannelEncodeConfig> _encodeConfigs =
      <int, NvrChannelEncodeConfig>{};
  final Map<int, NvrMotionDetectConfig> _motionConfigs =
      <int, NvrMotionDetectConfig>{};
  final Map<int, NvrRecordConfig> _recordConfigs =
      <int, NvrRecordConfig>{};

  // Estados de salvamento
  bool _isSaving = false;

  // Controllers para edição
  final Map<int, TextEditingController> _titleControllers =
      <int, TextEditingController>{};
  late final TextEditingController _hostNameController;
  late final TextEditingController _hostIpController;
  late final TextEditingController _submaskController;
  late final TextEditingController _gatewayController;
  late final TextEditingController _tcpPortController;
  late final TextEditingController _httpPortController;

  @override
  void initState() {
    super.initState();
    _selectedChannel = widget.initialChannelIndex.clamp(
      0,
      widget.device.channelCount > 0 ? widget.device.channelCount - 1 : 0,
    );

    _tabController = TabController(
      length: 8,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 7),
    );

    _hostNameController = TextEditingController();
    _hostIpController = TextEditingController();
    _submaskController = TextEditingController();
    _gatewayController = TextEditingController();
    _tcpPortController = TextEditingController();
    _httpPortController = TextEditingController();

    _client = DvripClient(
      host: widget.device.host,
      port: widget.device.tcpPort,
      timeout: const Duration(seconds: 6),
    );

    unawaited(_connectAndLoadAll());
  }

  @override
  void dispose() {
    _tabController.dispose();
    _hostNameController.dispose();
    _hostIpController.dispose();
    _submaskController.dispose();
    _gatewayController.dispose();
    _tcpPortController.dispose();
    _httpPortController.dispose();
    for (final TextEditingController c in _titleControllers.values) {
      c.dispose();
    }
    unawaited(_client.close());
    super.dispose();
  }

  Future<void> _connectAndLoadAll() async {
    setState(() {
      _isConnecting = true;
      _errorMessage = null;
    });

    try {
      final Result<DvripSessionInfo> loginRes =
          await _client.loginAndFetchInfo(
        username: widget.device.username,
        password: widget.device.password,
      );

      if (loginRes is Failure<DvripSessionInfo>) {
        if (mounted) {
          setState(() {
            _isConnecting = false;
            _isConnected = false;
            _errorMessage = loginRes.message;
          });
        }
        return;
      }

      final DvripSessionInfo info = loginRes.dataOrNull!;
      _channelTitles = info.channels.map((ChannelEntity c) => c.name).toList();
      _initTitleControllers();

      // Carrega dados gerais em paralelo
      final List<dynamic> results = await Future.wait<dynamic>(<Future<dynamic>>[
        _client.fetchNvrSystemInfo(),
        _client.fetchGeneralConfig(),
        _client.fetchStorageInfo(),
        _client.fetchNetworkConfig(),
        _client.fetchDeviceTime(),
        _client.fetchChannelEncodeConfig(_selectedChannel),
        _client.fetchMotionDetectConfig(_selectedChannel),
        _client.fetchRecordConfig(_selectedChannel),
      ]);

      if (!mounted) return;

      setState(() {
        _isConnecting = false;
        _isConnected = true;

        if (results[0] is Success<NvrSystemInfo>) {
          _systemInfo = (results[0] as Success<NvrSystemInfo>).value;
        }
        if (results[1] is Success<NvrGeneralConfig>) {
          _generalConfig = (results[1] as Success<NvrGeneralConfig>).value;
        }
        if (results[2] is Success<NvrStorageInfo>) {
          _storageInfo = (results[2] as Success<NvrStorageInfo>).value;
        }
        if (results[3] is Success<NvrNetworkConfig>) {
          _networkConfig = (results[3] as Success<NvrNetworkConfig>).value;
          _hostNameController.text = _networkConfig!.hostName;
          _hostIpController.text = _networkConfig!.hostIp;
          _submaskController.text = _networkConfig!.submask;
          _gatewayController.text = _networkConfig!.gateway;
          _tcpPortController.text = _networkConfig!.tcpPort.toString();
          _httpPortController.text = _networkConfig!.httpPort.toString();
        }
        if (results[4] is Success<String>) {
          _deviceClockTime = (results[4] as Success<String>).value;
        }
        if (results[5] is Success<NvrChannelEncodeConfig>) {
          _encodeConfigs[_selectedChannel] =
              (results[5] as Success<NvrChannelEncodeConfig>).value;
        }
        if (results[6] is Success<NvrMotionDetectConfig>) {
          _motionConfigs[_selectedChannel] =
              (results[6] as Success<NvrMotionDetectConfig>).value;
        }
        if (results[7] is Success<NvrRecordConfig>) {
          _recordConfigs[_selectedChannel] =
              (results[7] as Success<NvrRecordConfig>).value;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _isConnected = false;
          _errorMessage = 'Erro ao comunicar com o NVR: $e';
        });
      }
    }
  }

  void _initTitleControllers() {
    for (int i = 0; i < _channelTitles.length; i++) {
      if (!_titleControllers.containsKey(i)) {
        _titleControllers[i] = TextEditingController(text: _channelTitles[i]);
      } else {
        _titleControllers[i]!.text = _channelTitles[i];
      }
    }
  }

  Future<void> _loadChannelConfigs(int channel) async {
    setState(() => _selectedChannel = channel);

    final List<dynamic> res = await Future.wait<dynamic>(<Future<dynamic>>[
      if (!_encodeConfigs.containsKey(channel))
        _client.fetchChannelEncodeConfig(channel)
      else
        Future<dynamic>.value(null),
      if (!_motionConfigs.containsKey(channel))
        _client.fetchMotionDetectConfig(channel)
      else
        Future<dynamic>.value(null),
      if (!_recordConfigs.containsKey(channel))
        _client.fetchRecordConfig(channel)
      else
        Future<dynamic>.value(null),
    ]);

    if (!mounted) return;

    setState(() {
      if (res[0] is Success<NvrChannelEncodeConfig>) {
        _encodeConfigs[channel] =
            (res[0] as Success<NvrChannelEncodeConfig>).value;
      }
      if (res[1] is Success<NvrMotionDetectConfig>) {
        _motionConfigs[channel] =
            (res[1] as Success<NvrMotionDetectConfig>).value;
      }
      if (res[2] is Success<NvrRecordConfig>) {
        _recordConfigs[channel] =
            (res[2] as Success<NvrRecordConfig>).value;
      }
    });
  }

  void _showFeedback(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor:
            isError ? XmeyeColors.recordRed : XmeyeColors.onlineGreen,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: XmeyeColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('Configurações: ${widget.device.name}'),
            Text(
              '${widget.device.host}:${widget.device.tcpPort} • DVRIP Local • ${widget.device.channelCount} Canais',
              style: const TextStyle(fontSize: 12, color: XmeyeColors.textSecondary),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Recarregar do NVR',
            icon: _isConnecting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
            onPressed: _isConnecting ? null : _connectAndLoadAll,
          ),
          const SizedBox(width: 4),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: XmeyeColors.primary,
          labelColor: XmeyeColors.primary,
          unselectedLabelColor: XmeyeColors.textSecondary,
          tabs: const <Widget>[
            Tab(icon: Icon(Icons.info_outline, size: 20), text: 'Sistema & Info'),
            Tab(icon: Icon(Icons.video_settings, size: 20), text: 'Codificação (Encode)'),
            Tab(icon: Icon(Icons.motion_photos_on, size: 20), text: 'Detecção Movimento'),
            Tab(icon: Icon(Icons.album_outlined, size: 20), text: 'Gravação (Record)'),
            Tab(icon: Icon(Icons.storage, size: 20), text: 'Armazenamento & HD'),
            Tab(icon: Icon(Icons.lan, size: 20), text: 'Rede IP'),
            Tab(icon: Icon(Icons.access_time, size: 20), text: 'Data & Hora'),
            Tab(icon: Icon(Icons.subtitles, size: 20), text: 'Títulos dos Canais'),
          ],
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isConnecting) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text(
              'Conectando ao NVR via DVRIP (Porta 34567)...',
              style: TextStyle(color: XmeyeColors.textSecondary),
            ),
          ],
        ),
      );
    }

    if (!_isConnected || _errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.error_outline, size: 48, color: XmeyeColors.recordRed),
              const SizedBox(height: 16),
              const Text(
                'Falha na Conexão com o Gravador',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage ?? 'Não foi possível autenticar ou receber dados do NVR.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: XmeyeColors.textSecondary),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: _connectAndLoadAll,
                icon: const Icon(Icons.refresh),
                label: const Text('Tentar Novamente'),
              ),
            ],
          ),
        ),
      );
    }

    return TabBarView(
      controller: _tabController,
      children: <Widget>[
        _buildSystemTab(),
        _buildEncodeTab(),
        _buildMotionTab(),
        _buildRecordTab(),
        _buildStorageTab(),
        _buildNetworkTab(),
        _buildTimeTab(),
        _buildChannelTitlesTab(),
      ],
    );
  }

  // ==========================================
  // TAB 1: SISTEMA & INFO
  // ==========================================
  Widget _buildSystemTab() {
    final NvrSystemInfo sys = _systemInfo ?? const NvrSystemInfo();
    final NvrGeneralConfig gen = _generalConfig ?? const NvrGeneralConfig();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.dvr, color: XmeyeColors.primary),
                    SizedBox(width: 8),
                    Text(
                      'Identificação do Hardware',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(height: 24),
                _buildInfoRow('Modelo de Hardware', sys.hardware.isEmpty ? 'N/A' : sys.hardware),
                _buildInfoRow('Número de Série (SN)', sys.serialNumber.isEmpty ? widget.device.serialNumber : sys.serialNumber),
                _buildInfoRow('Versão do Firmware', sys.softwareVersion.isEmpty ? 'N/A' : sys.softwareVersion),
                _buildInfoRow('Data de Compilação (Build)', sys.buildTime.isEmpty ? 'N/A' : sys.buildTime),
                _buildInfoRow('Canais Físicos de Vídeo', sys.videoInChannels.toString()),
                _buildInfoRow('Canais Digitais de Rede', sys.digitalChannels.toString()),
                _buildInfoRow('Canais de Intercom / Áudio', sys.talkInChannels.toString()),
                _buildInfoRow('Tipo de Dispositivo', sys.deviceType),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.tune, color: XmeyeColors.primary),
                    SizedBox(width: 8),
                    Text(
                      'Parâmetros Gerais do NVR',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(height: 24),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Nome do Gravador'),
                  subtitle: Text(gen.machineName),
                  leading: const Icon(Icons.badge_outlined),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Sobrescrita de Gravações no Disco'),
                  subtitle: Text(
                    gen.isOverWriteEnabled
                        ? 'Sobrescrever as mais antigas quando o HD estiver cheio (Recomendado)'
                        : 'Parar gravação quando o HD estiver cheio',
                  ),
                  trailing: Switch(
                    value: gen.isOverWriteEnabled,
                    onChanged: (bool val) {
                      setState(() {
                        _generalConfig = gen.copyWith(
                          overwrite: val ? 'OverWrite' : 'StopRecord',
                        );
                      });
                    },
                  ),
                ),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Formato Padrão de Vídeo'),
                  subtitle: const Text('NTSC (30 FPS Brasil/EUA) ou PAL (25 FPS Europa)'),
                  trailing: DropdownButton<String>(
                    value: gen.videoFormat,
                    underline: const SizedBox.shrink(),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(value: 'NTSC', child: Text('NTSC (30 FPS)')),
                      DropdownMenuItem<String>(value: 'PAL', child: Text('PAL (25 FPS)')),
                    ],
                    onChanged: (String? val) {
                      if (val != null) {
                        setState(() {
                          _generalConfig = gen.copyWith(videoFormat: val);
                        });
                      }
                    },
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _isSaving ? null : _saveGeneralConfig,
                    icon: const Icon(Icons.save),
                    label: const Text('Salvar Parâmetros Gerais'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.restart_alt, color: XmeyeColors.recordRed),
                    SizedBox(width: 8),
                    Text(
                      'Operações de Reinicialização & Manutenção',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(height: 24),
                const Text(
                  'Reinicia remotamente o computador de bordo do gravador ou restaura as definições originais de fábrica.',
                  style: TextStyle(color: XmeyeColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: XmeyeColors.primary,
                        ),
                        onPressed: _confirmReboot,
                        icon: const Icon(Icons.power_settings_new),
                        label: const Text('Reiniciar NVR'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: XmeyeColors.recordRed,
                        ),
                        onPressed: _confirmRestoreDefaults,
                        icon: const Icon(Icons.restore),
                        label: const Text('Restaurar Padrões'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 2: CODIFICAÇÃO (ENCODE)
  // ==========================================
  Widget _buildEncodeTab() {
    final NvrChannelEncodeConfig? enc = _encodeConfigs[_selectedChannel];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _buildChannelSelectorHeader(),
        const SizedBox(height: 12),
        if (enc == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          )
        else ...<Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.hd, color: XmeyeColors.primary),
                      const SizedBox(width: 8),
                      Text(
                        'Fluxo Principal (Main Stream / HD) - Canal ${_selectedChannel + 1}',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  _buildDropdownRow<String>(
                    label: 'Resolução Principal',
                    value: enc.mainFormat.resolution,
                    items: const <String>['1080P', '1080N', '720P', 'D1', '3M', '4M', '5M', '4K'],
                    onChanged: (String val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          mainFormat: enc.mainFormat.copyWith(resolution: val),
                        );
                      });
                    },
                  ),
                  _buildDropdownRow<int>(
                    label: 'Taxa de Quadros (FPS)',
                    value: enc.mainFormat.fps,
                    items: const <int>[10, 12, 15, 20, 25, 30],
                    itemLabels: (int v) => '$v FPS',
                    onChanged: (int val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          mainFormat: enc.mainFormat.copyWith(fps: val),
                        );
                      });
                    },
                  ),
                  _buildDropdownRow<int>(
                    label: 'Qualidade de Imagem',
                    value: enc.mainFormat.quality,
                    items: const <int>[1, 2, 3, 4, 5, 6],
                    itemLabels: (int v) => switch (v) {
                      1 => '1 - Muito Baixa',
                      2 => '2 - Baixa',
                      3 => '3 - Normal',
                      4 => '4 - Boa',
                      5 => '5 - Muito Boa',
                      6 => '6 - Excelente',
                      _ => '$v',
                    },
                    onChanged: (int val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          mainFormat: enc.mainFormat.copyWith(quality: val),
                        );
                      });
                    },
                  ),
                  _buildDropdownRow<String>(
                    label: 'Compressão de Vídeo',
                    value: enc.mainFormat.compression,
                    items: const <String>['H.264', 'H.265'],
                    onChanged: (String val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          mainFormat: enc.mainFormat.copyWith(compression: val),
                        );
                      });
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Smart H.264 / H.265+ (Economia de Banda)'),
                    subtitle: const Text('Otimiza taxa de bits dinamicamente em cenas estáticas'),
                    value: enc.smartH264,
                    onChanged: (bool val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(smartH264: val);
                      });
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Áudio do Fluxo Principal'),
                    subtitle: const Text('Inclui trilha sonora G.711A no stream HD'),
                    value: enc.mainFormat.audioEnable,
                    onChanged: (bool val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          mainFormat: enc.mainFormat.copyWith(audioEnable: val),
                        );
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.sd, color: XmeyeColors.primary),
                      const SizedBox(width: 8),
                      Text(
                        'Fluxo Secundário (Extra Stream / SD) - Canal ${_selectedChannel + 1}',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  _buildDropdownRow<String>(
                    label: 'Resolução Secundária',
                    value: enc.extraFormat.resolution,
                    items: const <String>['D1', 'CIF', 'QCIF', '720P'],
                    onChanged: (String val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          extraFormat: enc.extraFormat.copyWith(resolution: val),
                        );
                      });
                    },
                  ),
                  _buildDropdownRow<int>(
                    label: 'Taxa de Quadros (FPS)',
                    value: enc.extraFormat.fps,
                    items: const <int>[8, 10, 12, 15, 20, 25],
                    itemLabels: (int v) => '$v FPS',
                    onChanged: (int val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          extraFormat: enc.extraFormat.copyWith(fps: val),
                        );
                      });
                    },
                  ),
                  _buildDropdownRow<int>(
                    label: 'Qualidade do Sub-Stream',
                    value: enc.extraFormat.quality,
                    items: const <int>[1, 2, 3, 4, 5, 6],
                    itemLabels: (int v) => '$v / 6',
                    onChanged: (int val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          extraFormat: enc.extraFormat.copyWith(quality: val),
                        );
                      });
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Sub-Stream Ativo (Mosaico)'),
                    value: enc.extraFormat.videoEnable,
                    onChanged: (bool val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          extraFormat: enc.extraFormat.copyWith(videoEnable: val),
                        );
                      });
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Áudio no Sub-Stream'),
                    value: enc.extraFormat.audioEnable,
                    onChanged: (bool val) {
                      setState(() {
                        _encodeConfigs[_selectedChannel] = enc.copyWith(
                          extraFormat: enc.extraFormat.copyWith(audioEnable: val),
                        );
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isSaving ? null : () => _saveChannelEncode(enc),
              icon: const Icon(Icons.save),
              label: Text('Salvar Codificação do Canal ${_selectedChannel + 1}'),
            ),
          ),
        ],
      ],
    );
  }

  // ==========================================
  // TAB 3: DETECÇÃO DE MOVIMENTO (MOTION)
  // ==========================================
  Widget _buildMotionTab() {
    final NvrMotionDetectConfig? mot = _motionConfigs[_selectedChannel];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _buildChannelSelectorHeader(),
        const SizedBox(height: 12),
        if (mot == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          )
        else ...<Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Detecção de Movimento no Canal ${_selectedChannel + 1}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    subtitle: const Text('Analisa alterações ópticas em tempo real'),
                    value: mot.enabled,
                    onChanged: (bool val) {
                      setState(() {
                        _motionConfigs[_selectedChannel] = mot.copyWith(enabled: val);
                      });
                    },
                  ),
                  const Divider(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Text(
                        'Sensibilidade de Detecção',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        mot.levelLabel,
                        style: const TextStyle(
                          color: XmeyeColors.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: mot.level.toDouble(),
                    min: 1,
                    max: 6,
                    divisions: 5,
                    label: mot.levelLabel,
                    onChanged: mot.enabled
                        ? (double val) {
                            setState(() {
                              _motionConfigs[_selectedChannel] =
                                  mot.copyWith(level: val.round());
                            });
                          }
                        : null,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Row(
                    children: <Widget>[
                      Icon(Icons.notification_important, color: XmeyeColors.primary),
                      SizedBox(width: 8),
                      Text(
                        'Ações ao Detectar Movimento',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Gravar Vídeo Automaticamente'),
                    subtitle: const Text('Cria um arquivo de gravação no HD do NVR'),
                    value: mot.recordEnable,
                    onChanged: mot.enabled
                        ? (bool val) => setState(() {
                              _motionConfigs[_selectedChannel] =
                                  mot.copyWith(recordEnable: val);
                            })
                        : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Capturar Foto / Snapshot'),
                    subtitle: const Text('Salva uma foto do quadro do evento'),
                    value: mot.snapEnable,
                    onChanged: mot.enabled
                        ? (bool val) => setState(() {
                              _motionConfigs[_selectedChannel] =
                                  mot.copyWith(snapEnable: val);
                            })
                        : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Alarme Sonoro no Gravador (Buzzer)'),
                    subtitle: const Text('Emite bipe sonoro no alto-falante do NVR físico'),
                    value: mot.buzzerEnable,
                    onChanged: mot.enabled
                        ? (bool val) => setState(() {
                              _motionConfigs[_selectedChannel] =
                                  mot.copyWith(buzzerEnable: val);
                            })
                        : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Notificação de Alarme'),
                    subtitle: const Text('Gera evento no log interno do gravador'),
                    value: mot.messageEnable,
                    onChanged: mot.enabled
                        ? (bool val) => setState(() {
                              _motionConfigs[_selectedChannel] =
                                  mot.copyWith(messageEnable: val);
                            })
                        : null,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isSaving ? null : () => _saveMotionConfig(mot),
              icon: const Icon(Icons.save),
              label: Text('Salvar Movimento do Canal ${_selectedChannel + 1}'),
            ),
          ),
        ],
      ],
    );
  }

  // ==========================================
  // TAB 4: GRAVAÇÃO NO HD (RECORD)
  // ==========================================
  Widget _buildRecordTab() {
    final NvrRecordConfig? rec = _recordConfigs[_selectedChannel];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _buildChannelSelectorHeader(),
        const SizedBox(height: 12),
        if (rec == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          )
        else ...<Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Row(
                    children: <Widget>[
                      Icon(Icons.album, color: XmeyeColors.primary),
                      SizedBox(width: 8),
                      Text(
                        'Modo de Gravação no HD',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  RadioGroup<NvrRecordMode>(
                    groupValue: rec.recordMode,
                    onChanged: (NvrRecordMode? mode) {
                      if (mode != null) {
                        setState(() {
                          _recordConfigs[_selectedChannel] =
                              rec.copyWith(recordMode: mode);
                        });
                      }
                    },
                    child: Column(
                      children: const <Widget>[
                        RadioListTile<NvrRecordMode>(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            'Por Evento / Detecção de Movimento (Recomendado)',
                          ),
                          subtitle: Text(
                            'Grava somente quando houver movimento. Economiza até 80% do HD.',
                          ),
                          value: NvrRecordMode.configRecord,
                        ),
                        RadioListTile<NvrRecordMode>(
                          contentPadding: EdgeInsets.zero,
                          title: Text('Contínua 24/7 (Sempre Gravar)'),
                          subtitle: Text(
                            'Grava ininterruptamente sem parar dia e noite.',
                          ),
                          value: NvrRecordMode.manualRecord,
                        ),
                        RadioListTile<NvrRecordMode>(
                          contentPadding: EdgeInsets.zero,
                          title: Text('Gravação Desativada'),
                          subtitle: Text(
                            'Não armazena nenhum vídeo deste canal no disco.',
                          ),
                          value: NvrRecordMode.closed,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Row(
                    children: <Widget>[
                      Icon(Icons.timer_outlined, color: XmeyeColors.primary),
                      SizedBox(width: 8),
                      Text(
                        'Parâmetros de Arquivos',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  _buildDropdownRow<int>(
                    label: 'Duração do Bloco de Gravação',
                    value: rec.packetLengthMinutes,
                    items: const <int>[15, 30, 60, 120],
                    itemLabels: (int v) => '$v Minutos',
                    onChanged: (int val) {
                      setState(() {
                        _recordConfigs[_selectedChannel] =
                            rec.copyWith(packetLengthMinutes: val);
                      });
                    },
                  ),
                  _buildDropdownRow<int>(
                    label: 'Tempo de Pré-Gravação',
                    value: rec.preRecordSeconds,
                    items: const <int>[0, 5, 10, 15, 20, 30],
                    itemLabels: (int v) => '$v Segundos',
                    onChanged: (int val) {
                      setState(() {
                        _recordConfigs[_selectedChannel] =
                            rec.copyWith(preRecordSeconds: val);
                      });
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Gravação Redundante'),
                    subtitle: const Text('Espelha gravação em múltiplos discos instalados'),
                    value: rec.redundancy,
                    onChanged: (bool val) {
                      setState(() {
                        _recordConfigs[_selectedChannel] = rec.copyWith(redundancy: val);
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isSaving ? null : () => _saveRecordConfig(rec),
              icon: const Icon(Icons.save),
              label: Text('Salvar Gravação do Canal ${_selectedChannel + 1}'),
            ),
          ),
        ],
      ],
    );
  }

  // ==========================================
  // TAB 5: ARMAZENAMENTO & HD
  // ==========================================
  Widget _buildStorageTab() {
    final NvrStorageInfo? st = _storageInfo;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.pie_chart_outline, color: XmeyeColors.primary),
                    SizedBox(width: 8),
                    Text(
                      'Visão Geral do HD do NVR',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(height: 20),
                if (st == null || st.partitions.isEmpty)
                  const Text('Nenhum disco rígido reportado pelo NVR.')
                else ...<Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'Capacidade Total: ${st.totalFormatted}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'Uso: ${st.usedPercent.toStringAsFixed(1)}%',
                        style: const TextStyle(
                          color: XmeyeColors.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: (st.usedPercent / 100.0).clamp(0.0, 1.0),
                      minHeight: 12,
                      backgroundColor: Colors.grey.shade300,
                      valueColor: const AlwaysStoppedAnimation<Color>(XmeyeColors.primary),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'Livre: ${st.freeFormatted}',
                        style: const TextStyle(color: XmeyeColors.textSecondary, fontSize: 13),
                      ),
                      const Text(
                        'Status: Normal / Gravando',
                        style: TextStyle(color: XmeyeColors.onlineGreen, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (st != null)
          ...st.partitions.where((NvrStoragePartition p) => p.totalSpaceMb > 0).map((NvrStoragePartition p) {
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          p.isCurrent ? Icons.disc_full : Icons.album,
                          color: p.isCurrent ? XmeyeColors.onlineGreen : XmeyeColors.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Disco Físico #${p.physicalNo} • Partição #${p.partNumber}${p.isCurrent ? " (Ativa)" : ""}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    _buildInfoRow('Tamanho da Partição', p.totalFormatted),
                    _buildInfoRow('Espaço Livre', p.freeFormatted),
                    _buildInfoRow('Primeira Gravação', p.oldStartTime.isEmpty ? 'N/A' : p.oldStartTime),
                    _buildInfoRow('Última Gravação', p.newEndTime.isEmpty ? 'N/A' : p.newEndTime),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: XmeyeColors.recordRed,
                        ),
                        onPressed: () => _confirmFormatPartition(p),
                        icon: const Icon(Icons.delete_forever, size: 18),
                        label: const Text('Formatar Partição / Limpar Gravações'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  // ==========================================
  // TAB 6: REDE IP
  // ==========================================
  Widget _buildNetworkTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.router, color: XmeyeColors.primary),
                    SizedBox(width: 8),
                    Text(
                      'Configurações TCP/IP do Gravador',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(height: 20),
                TextField(
                  controller: _hostNameController,
                  decoration: const InputDecoration(
                    labelText: 'Nome do Host (HostName)',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _hostIpController,
                  decoration: const InputDecoration(
                    labelText: 'Endereço IP Local',
                    prefixIcon: Icon(Icons.computer),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _submaskController,
                  decoration: const InputDecoration(
                    labelText: 'Máscara de Sub-rede',
                    prefixIcon: Icon(Icons.settings_ethernet),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _gatewayController,
                  decoration: const InputDecoration(
                    labelText: 'Gateway Padrão (Roteador)',
                    prefixIcon: Icon(Icons.alt_route),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _tcpPortController,
                        decoration: const InputDecoration(
                          labelText: 'Porta DVRIP TCP',
                          prefixIcon: Icon(Icons.cable),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _httpPortController,
                        decoration: const InputDecoration(
                          labelText: 'Porta HTTP Web',
                          prefixIcon: Icon(Icons.http),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildInfoRow('Endereço MAC', _networkConfig?.mac ?? 'N/A'),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _isSaving ? null : _saveNetworkConfig,
                    icon: const Icon(Icons.save),
                    label: const Text('Salvar Parâmetros de Rede'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 7: DATA & HORA
  // ==========================================
  Widget _buildTimeTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.schedule, color: XmeyeColors.primary),
                    SizedBox(width: 8),
                    Text(
                      'Relógio Interno do NVR',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(height: 20),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: BoxDecoration(
                      color: XmeyeColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: XmeyeColors.primary.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      _deviceClockTime ?? 'Aguardando leitura do relógio...',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: XmeyeColors.primary,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Sincronização com 1 Clique:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Atualiza instantaneamente o relógio interno do NVR com o horário exato do seu computador ou celular.',
                  style: TextStyle(color: XmeyeColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _isSaving ? null : _syncDeviceTimeNow,
                    icon: const Icon(Icons.sync),
                    label: const Text('Sincronizar com Horário Deste Dispositivo Agora'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 8: TÍTULOS DOS CANAIS
  // ==========================================
  Widget _buildChannelTitlesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.edit_note, color: XmeyeColors.primary),
                    SizedBox(width: 8),
                    Text(
                      'Nomes Gravados no NVR (OSD)',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(height: 20),
                const Text(
                  'Estes nomes são salvos na memória do próprio gravador e aparecem no OSD das câmeras e no app oficial.',
                  style: TextStyle(color: XmeyeColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                ...List<Widget>.generate(_channelTitles.length, (int i) {
                  final TextEditingController ctrl =
                      _titleControllers[i] ?? TextEditingController(text: _channelTitles[i]);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      controller: ctrl,
                      decoration: InputDecoration(
                        labelText: 'Canal ${i + 1}',
                        prefixIcon: const Icon(Icons.videocam_outlined),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _isSaving ? null : _saveChannelTitles,
                    icon: const Icon(Icons.save),
                    label: const Text('Salvar Nomes de Todos os Canais'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // COMPONENTES AUXILIARES
  // ==========================================
  Widget _buildChannelSelectorHeader() {
    final int count = widget.device.channelCount > 0 ? widget.device.channelCount : 8;

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: <Widget>[
          const Icon(Icons.camera_alt, color: XmeyeColors.primary, size: 20),
          const SizedBox(width: 8),
          const Text(
            'Canal:',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButton<int>(
              value: _selectedChannel,
              isExpanded: true,
              underline: const SizedBox.shrink(),
              items: List<DropdownMenuItem<int>>.generate(count, (int i) {
                final String label = i < _channelTitles.length ? _channelTitles[i] : 'CANAL ${i + 1}';
                return DropdownMenuItem<int>(
                  value: i,
                  child: Text('Canal ${i + 1} - $label'),
                );
              }),
              onChanged: (int? val) {
                if (val != null && val != _selectedChannel) {
                  _loadChannelConfigs(val);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDropdownRow<T>({
    required String label,
    required T value,
    required List<T> items,
    String Function(T)? itemLabels,
    required ValueChanged<T> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(label, style: const TextStyle(fontWeight: FontWeight.w500)),
          DropdownButton<T>(
            value: items.contains(value) ? value : items.first,
            underline: const SizedBox.shrink(),
            items: items.map((T item) {
              return DropdownMenuItem<T>(
                value: item,
                child: Text(itemLabels != null ? itemLabels(item) : item.toString()),
              );
            }).toList(),
            onChanged: (T? val) {
              if (val != null) onChanged(val);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(label, style: const TextStyle(color: XmeyeColors.textSecondary)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // AÇÕES DE PERSISTÊNCIA DVRIP
  // ==========================================
  Future<void> _saveGeneralConfig() async {
    if (_generalConfig == null) return;
    setState(() => _isSaving = true);
    final Result<void> res = await _client.saveGeneralConfig(_generalConfig!);
    if (mounted) setState(() => _isSaving = false);
    if (res.isSuccess) {
      _showFeedback('Parâmetros gerais do NVR salvos com sucesso!');
    } else {
      _showFeedback(res.errorOrNull ?? 'Falha ao salvar parâmetros gerais.', isError: true);
    }
  }

  Future<void> _saveChannelEncode(NvrChannelEncodeConfig config) async {
    setState(() => _isSaving = true);
    final Result<void> res = await _client.saveChannelEncodeConfig(_selectedChannel, config);
    if (mounted) setState(() => _isSaving = false);
    if (res.isSuccess) {
      _showFeedback('Codificação do Canal ${_selectedChannel + 1} salva com sucesso!');
    } else {
      _showFeedback(res.errorOrNull ?? 'Falha ao salvar codificação.', isError: true);
    }
  }

  Future<void> _saveMotionConfig(NvrMotionDetectConfig config) async {
    setState(() => _isSaving = true);
    final Result<void> res = await _client.saveMotionDetectConfig(_selectedChannel, config);
    if (mounted) setState(() => _isSaving = false);
    if (res.isSuccess) {
      _showFeedback('Detecção de movimento do Canal ${_selectedChannel + 1} salva com sucesso!');
    } else {
      _showFeedback(res.errorOrNull ?? 'Falha ao salvar detecção de movimento.', isError: true);
    }
  }

  Future<void> _saveRecordConfig(NvrRecordConfig config) async {
    setState(() => _isSaving = true);
    final Result<void> res = await _client.saveRecordConfig(_selectedChannel, config);
    if (mounted) setState(() => _isSaving = false);
    if (res.isSuccess) {
      _showFeedback('Configuração de gravação do Canal ${_selectedChannel + 1} salva com sucesso!');
    } else {
      _showFeedback(res.errorOrNull ?? 'Falha ao salvar gravação.', isError: true);
    }
  }

  Future<void> _saveNetworkConfig() async {
    if (_networkConfig == null) return;
    final NvrNetworkConfig updated = _networkConfig!.copyWith(
      hostName: _hostNameController.text.trim(),
      hostIp: _hostIpController.text.trim(),
      submask: _submaskController.text.trim(),
      gateway: _gatewayController.text.trim(),
      tcpPort: int.tryParse(_tcpPortController.text.trim()) ?? 34567,
      httpPort: int.tryParse(_httpPortController.text.trim()) ?? 80,
    );
    setState(() => _isSaving = true);
    final Result<void> res = await _client.saveNetworkConfig(updated);
    if (mounted) setState(() => _isSaving = false);
    if (res.isSuccess) {
      _showFeedback('Configurações de rede salvas com sucesso!');
    } else {
      _showFeedback(res.errorOrNull ?? 'Falha ao salvar configurações de rede.', isError: true);
    }
  }

  Future<void> _syncDeviceTimeNow() async {
    setState(() => _isSaving = true);
    final Result<void> res = await _client.syncDeviceTime(DateTime.now());
    if (res.isSuccess) {
      final Result<String> clockRes = await _client.fetchDeviceTime();
      if (mounted) {
        setState(() {
          _isSaving = false;
          if (clockRes.isSuccess) _deviceClockTime = clockRes.dataOrNull;
        });
      }
      _showFeedback('Relógio do NVR sincronizado com sucesso com este dispositivo!');
    } else {
      if (mounted) setState(() => _isSaving = false);
      _showFeedback(res.errorOrNull ?? 'Falha ao sincronizar horário.', isError: true);
    }
  }

  Future<void> _saveChannelTitles() async {
    final List<String> titles = <String>[];
    for (int i = 0; i < _channelTitles.length; i++) {
      titles.add(_titleControllers[i]?.text.trim() ?? 'CANAL ${i + 1}');
    }
    setState(() => _isSaving = true);
    final Result<void> res = await _client.saveChannelTitles(titles);
    if (mounted) setState(() => _isSaving = false);
    if (res.isSuccess) {
      _channelTitles = titles;
      // Atualiza também na lista do dispositivo localmente
      final List<ChannelEntity> updatedChannels = <ChannelEntity>[];
      for (int i = 0; i < titles.length; i++) {
        updatedChannels.add(ChannelEntity(index: i, name: titles[i]));
      }
      await widget.repository.saveDevice(
        widget.device.copyWith(channels: updatedChannels),
      );
      _showFeedback('Nomes de todos os canais salvos com sucesso no NVR!');
    } else {
      _showFeedback(res.errorOrNull ?? 'Falha ao salvar nomes dos canais.', isError: true);
    }
  }

  Future<void> _confirmReboot() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Reiniciar Gravador?'),
        content: const Text(
          'O NVR será reiniciado remotamente. As conexões de vídeo serão temporariamente interrompidas.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: XmeyeColors.recordRed),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reiniciar Agora'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      final Result<void> res = await _client.rebootDevice();
      if (res.isSuccess) {
        _showFeedback('Comando de reinicialização enviado ao NVR!');
      } else {
        _showFeedback(res.errorOrNull ?? 'Erro ao reiniciar.', isError: true);
      }
    }
  }

  Future<void> _confirmRestoreDefaults() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Restaurar Padrões de Fábrica?'),
        content: const Text(
          'Atenção: todas as configurações personalizadas do gravador serão redefinidas para o estado original.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: XmeyeColors.recordRed),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restaurar Padrões'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      final Result<void> res = await _client.restoreFactoryDefaults();
      if (res.isSuccess) {
        _showFeedback('Comando de restauração enviado ao NVR!');
      } else {
        _showFeedback(res.errorOrNull ?? 'Erro ao restaurar.', isError: true);
      }
    }
  }

  Future<void> _confirmFormatPartition(NvrStoragePartition partition) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Formatar Partição #${partition.partNumber}?'),
        content: Text(
          'ATENÇÃO: Todas as gravações desta partição (${partition.totalFormatted}) serão permanentemente apagadas!',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: XmeyeColors.recordRed),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sim, Formatar Partição'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isSaving = true);
      final Result<void> res = await _client.formatStoragePartition(
        serialNo: partition.logicSerialNo,
        partNo: partition.partNumber,
      );
      if (mounted) setState(() => _isSaving = false);
      if (res.isSuccess) {
        _showFeedback('Partição formatada com sucesso!');
        _connectAndLoadAll();
      } else {
        _showFeedback(res.errorOrNull ?? 'Falha ao formatar partição.', isError: true);
      }
    }
  }
}
