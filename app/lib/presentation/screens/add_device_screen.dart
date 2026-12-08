import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../data/network/lan_discovery_service.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';
import '../widgets/device_kind_icon.dart';

/// Estado da identificação automática do tipo de dispositivo pelo IP digitado.
enum _DetectionStatus { idle, probing, found, notFound }

/// Tela de adição/edição de dispositivo replicando `AddDeviceFragment` (`fragment_add_device.xml`)
/// e `AddDeviceBySearchActivity` (busca LAN UDP 34569).
class AddDeviceScreen extends StatefulWidget {
  final DeviceEntity? existingDevice;
  final IDeviceRepository? repository;

  const AddDeviceScreen({
    super.key,
    this.existingDevice,
    this.repository,
  });

  @override
  State<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends State<AddDeviceScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _tcpPortCtrl;
  late final TextEditingController _rtspPortCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;

  final LanDiscoveryService _discoveryService = LanDiscoveryService();

  bool _obscurePassword = true;
  bool _isConnecting = false;
  bool _isSearchingLan = false;
  String? _statusMessage;
  List<DiscoveredDevice> _discoveredDevices = const <DiscoveredDevice>[];

  static const String _defaultDeviceName = 'Dispositivo Local';
  static const Duration _probeDebounce = Duration(milliseconds: 700);
  Timer? _probeTimer;
  _DetectionStatus _detectionStatus = _DetectionStatus.idle;
  DiscoveredDevice? _detectedDevice;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    final DeviceEntity? dev = widget.existingDevice;
    _nameCtrl = TextEditingController(text: dev?.name ?? _defaultDeviceName);
    _hostCtrl = TextEditingController(text: dev?.host ?? '');
    _tcpPortCtrl = TextEditingController(
      text: (dev?.tcpPort ?? 34567).toString(),
    );
    _rtspPortCtrl = TextEditingController(
      text: (dev?.rtspPort ?? 554).toString(),
    );
    _userCtrl = TextEditingController(text: dev?.username ?? 'admin');
    _passCtrl = TextEditingController(text: dev?.password ?? '');
    _hostCtrl.addListener(_scheduleProbe);
    if (_hostCtrl.text.trim().isNotEmpty) {
      _scheduleProbe();
    }
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    _tabController.dispose();
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _tcpPortCtrl.dispose();
    _rtspPortCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _runLanDiscovery() async {
    if (_isSearchingLan) {
      return;
    }
    setState(() {
      _isSearchingLan = true;
      _statusMessage = null;
    });

    final AppSettingsEntity? settings = await widget.repository?.loadSettings();
    final Duration discoveryTimeout = Duration(
      milliseconds: (settings?.lanDiscoveryTimeoutMs ?? 3000).clamp(1000, 15000),
    );

    final Result<List<DiscoveredDevice>> res =
        await _discoveryService.discoverDevices(timeout: discoveryTimeout);

    if (!mounted) {
      return;
    }
    setState(() {
      _isSearchingLan = false;
      if (res is Success<List<DiscoveredDevice>>) {
        _discoveredDevices = res.value;
      } else if (res is Failure<List<DiscoveredDevice>>) {
        _statusMessage = res.message;
      }
    });
  }

  /// Agenda (com debounce) a identificação do host digitado, para não disparar
  /// uma consulta UDP a cada tecla.
  void _scheduleProbe() {
    _probeTimer?.cancel();
    final String host = _hostCtrl.text.trim();
    if (_detectedDevice?.hostIp == host &&
        _detectionStatus == _DetectionStatus.found) {
      return;
    }
    if (host.isEmpty) {
      if (_detectionStatus != _DetectionStatus.idle) {
        setState(() {
          _detectionStatus = _DetectionStatus.idle;
          _detectedDevice = null;
        });
      }
      return;
    }
    _probeTimer = Timer(_probeDebounce, () => _probeHost(host));
  }

  Future<void> _probeHost(String host) async {
    setState(() => _detectionStatus = _DetectionStatus.probing);
    final Result<DiscoveredDevice?> res =
        await _discoveryService.probeHost(host);
    // Descarta respostas antigas caso o usuário tenha alterado o IP no meio.
    if (!mounted || _hostCtrl.text.trim() != host) {
      return;
    }
    final DiscoveredDevice? device = res.dataOrNull;
    setState(() {
      _detectedDevice = device;
      _detectionStatus =
          device != null ? _DetectionStatus.found : _DetectionStatus.notFound;
      if (device != null) {
        _applyDiscoveredDefaults(device);
      }
    });
  }

  /// Preenche porta e nome sugerido sem sobrescrever o que o usuário digitou.
  void _applyDiscoveredDefaults(DiscoveredDevice d) {
    _tcpPortCtrl.text = d.tcpPort.toString();
    final String currentName = _nameCtrl.text.trim();
    if (currentName.isEmpty || currentName == _defaultDeviceName) {
      _nameCtrl.text = d.hostName;
    }
  }

  void _selectDiscovered(DiscoveredDevice d) {
    _probeTimer?.cancel();
    setState(() {
      // Define o resultado antes do IP para que o listener não refaça a sondagem.
      _detectedDevice = d;
      _detectionStatus = _DetectionStatus.found;
      _hostCtrl.text = d.hostIp;
      _nameCtrl.text = d.hostName;
      _tcpPortCtrl.text = d.tcpPort.toString();
      _tabController.animateTo(0);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${d.kind.label} ${d.hostName} (${d.hostIp}) selecionado. Informe usuário/senha e clique em Confirmar.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _submitDevice() async {
    final FormState? form = _formKey.currentState;
    if (form == null || !form.validate() || _isConnecting) {
      return;
    }

    final String name = _nameCtrl.text.trim();
    final String host = _hostCtrl.text.trim();
    final int tcpPort = int.tryParse(_tcpPortCtrl.text.trim()) ?? 34567;
    final int rtspPort = int.tryParse(_rtspPortCtrl.text.trim()) ?? 554;
    final String user = _userCtrl.text.trim();
    final String pass = _passCtrl.text;

    setState(() {
      _isConnecting = true;
      _statusMessage = 'Autenticando no dispositivo via DVRIP ($host:$tcpPort)...';
    });

    final AppSettingsEntity? settings = await widget.repository?.loadSettings();
    final DvripClient client = DvripClient(
      host: host,
      port: tcpPort,
      timeout: Duration(
        seconds: (settings?.dvripTimeoutSeconds ?? 5).clamp(2, 30),
      ),
      keepAliveInterval: Duration(
        seconds: (settings?.keepAliveSeconds ?? 20).clamp(5, 120),
      ),
    );
    final Result<DvripSessionInfo> loginRes = await client.loginAndFetchInfo(
      username: user,
      password: pass,
    );
    await client.close();

    if (!mounted) {
      return;
    }

    if (loginRes is Success<DvripSessionInfo>) {
      final DvripSessionInfo info = loginRes.value;
      final List<ChannelEntity> mergedChannels = widget.existingDevice != null
          ? widget.existingDevice!.mergeRemoteChannels(
              info.channels,
              remoteChannelCount: info.channelCount,
            )
          : info.channels;
      final DeviceEntity resultDevice = DeviceEntity(
        id: widget.existingDevice?.id ??
            '${host}_$tcpPort',
        name: name.isEmpty ? host : name,
        host: host,
        tcpPort: tcpPort,
        rtspPort: rtspPort,
        username: user,
        password: pass,
        serialNumber: info.serialNumber.isNotEmpty
            ? info.serialNumber
            : (widget.existingDevice?.serialNumber ?? ''),
        deviceType: info.deviceType,
        channelCount: info.channelCount,
        channels: mergedChannels,
        isOnline: true,
      );
      Navigator.of(context).pop(resultDevice);
    } else if (loginRes is Failure<DvripSessionInfo>) {
      setState(() {
        _isConnecting = false;
        _statusMessage = loginRes.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isEditing = widget.existingDevice != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Editar Dispositivo' : 'Adicionar Dispositivo'),
        bottom: TabBar(
          controller: _tabController,
          labelColor: XmeyeColors.primary,
          unselectedLabelColor: XmeyeColors.textSecondary,
          indicatorColor: XmeyeColors.primary,
          onTap: (int idx) {
            if (idx == 1 && _discoveredDevices.isEmpty) {
              _runLanDiscovery();
            }
          },
          tabs: const <Widget>[
            Tab(icon: Icon(Icons.settings_ethernet), text: 'IP / Porta Manual'),
            Tab(icon: Icon(Icons.radar), text: 'Busca na Rede (LAN)'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: <Widget>[
          _buildManualForm(),
          _buildLanSearchTab(),
        ],
      ),
    );
  }

  Widget _buildManualForm() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextFormField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nome do Dispositivo',
                        hintText: 'Ex: Câmera Fachada, NVR Loja',
                        prefixIcon: Icon(Icons.videocam_outlined),
                        border: OutlineInputBorder(),
                      ),
                      validator: (String? v) =>
                          (v == null || v.trim().isEmpty)
                              ? 'Informe um nome'
                              : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _hostCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Endereço IP ou Host (LAN)',
                        hintText: 'Ex: 10.0.0.10',
                        prefixIcon: Icon(Icons.lan_outlined),
                        border: OutlineInputBorder(),
                      ),
                      validator: (String? v) =>
                          (v == null || v.trim().isEmpty)
                              ? 'Informe o endereço IP'
                              : null,
                    ),
                    _buildDetectionBanner(),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextFormField(
                            controller: _tcpPortCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Porta TCP (DVRIP)',
                              hintText: '34567',
                              prefixIcon: Icon(Icons.numbers),
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _rtspPortCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Porta RTSP',
                              hintText: '554',
                              prefixIcon: Icon(Icons.live_tv),
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _userCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Usuário',
                        hintText: 'admin',
                        prefixIcon: Icon(Icons.person_outline),
                        border: OutlineInputBorder(),
                      ),
                      validator: (String? v) =>
                          (v == null || v.trim().isEmpty)
                              ? 'Informe o usuário'
                              : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _passCtrl,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: 'Senha',
                        prefixIcon: const Icon(Icons.lock_outline),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_off
                                : Icons.visibility,
                          ),
                          onPressed: () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                        ),
                      ),
                    ),
                    if (_statusMessage != null) ...<Widget>[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _isConnecting
                              ? XmeyeColors.primary.withValues(alpha: 0.1)
                              : XmeyeColors.recordRed.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _statusMessage!,
                          style: TextStyle(
                            color: _isConnecting
                                ? XmeyeColors.primary
                                : XmeyeColors.recordRed,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: _isConnecting ? null : _submitDevice,
                      icon: _isConnecting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_circle_outline),
                      label: Text(
                        _isConnecting
                            ? 'Conectando e Lendo Canais...'
                            : 'Confirmar (Conectar Direto)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () {
                        _tabController.animateTo(1);
                        if (_discoveredDevices.isEmpty) {
                          _runLanDiscovery();
                        }
                      },
                      icon: const Icon(Icons.wifi_tethering),
                      label: const Text('Buscar Dispositivos na Rede Local (UDP 34569)'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Resumo "2 gravadores e 3 câmeras encontrados" da busca LAN.
  String _lanSummary() {
    if (_discoveredDevices.isEmpty) {
      return 'Nenhum dispositivo encontrado na sub-rede local';
    }
    final int recorders =
        _discoveredDevices.where((DiscoveredDevice d) => d.kind.isRecorder).length;
    final int cameras = _discoveredDevices.length - recorders;
    final List<String> parts = <String>[
      if (recorders > 0) '$recorders ${recorders == 1 ? 'gravador' : 'gravadores'}',
      if (cameras > 0) '$cameras ${cameras == 1 ? 'câmera' : 'câmeras'}',
    ];
    return 'Encontrados: ${parts.join(' e ')}';
  }

  /// Mostra, logo abaixo do campo de IP, o tipo identificado automaticamente.
  Widget _buildDetectionBanner() {
    final DiscoveredDevice? d = _detectedDevice;
    final (IconData icon, Color color, Widget content) = switch (_detectionStatus) {
      _DetectionStatus.idle => (Icons.info_outline, XmeyeColors.textSecondary, const SizedBox.shrink()),
      _DetectionStatus.probing => (
          Icons.radar,
          XmeyeColors.primary,
          const Text('Identificando o dispositivo na rede local...'),
        ),
      _DetectionStatus.found when d != null => (
          d.kind.icon,
          d.kind.accentColor,
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '${d.kind.label} identificado',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              DeviceKindBadge(kind: d.kind, channelCount: d.channelCount),
              if (d.serialNumber.isNotEmpty)
                Text(
                  'SN ${d.serialNumber}',
                  style: const TextStyle(fontSize: 11.5),
                ),
            ],
          ),
        ),
      _ => (
          Icons.help_outline,
          XmeyeColors.textSecondary,
          const Text(
            'Não foi possível identificar pela rede local. '
            'O tipo (NVR ou câmera) será detectado ao conectar.',
          ),
        ),
    };
    if (_detectionStatus == _DetectionStatus.idle) {
      return const SizedBox(height: 0);
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: <Widget>[
            if (_detectionStatus == _DetectionStatus.probing)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: DefaultTextStyle.merge(
                style: TextStyle(fontSize: 12.5, color: color),
                child: content,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLanSearchTab() {
    return Column(
      children: <Widget>[
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: <Widget>[
              const Icon(Icons.router, color: XmeyeColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _isSearchingLan
                      ? 'Enviando broadcast UDP na porta 34569...'
                      : _lanSummary(),
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              ElevatedButton.icon(
                onPressed: _isSearchingLan ? null : _runLanDiscovery,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Buscar'),
              ),
            ],
          ),
        ),
        if (_isSearchingLan) const LinearProgressIndicator(),
        Expanded(
          child: _discoveredDevices.isEmpty && !_isSearchingLan
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(
                        Icons.wifi_find,
                        size: 56,
                        color: XmeyeColors.textSecondary,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Nenhum dispositivo listado ainda.',
                        style: TextStyle(color: XmeyeColors.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: _runLanDiscovery,
                        child: const Text('Iniciar Busca LAN'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _discoveredDevices.length,
                  itemBuilder: (BuildContext context, int index) {
                    final DiscoveredDevice d = _discoveredDevices[index];
                    final DeviceKind kind = d.kind;
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: kind.accentColor,
                          foregroundColor: Colors.white,
                          child: Icon(kind.icon),
                        ),
                        title: Text(
                          '${d.hostName} (${d.hostIp}:${d.tcpPort})',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const SizedBox(height: 4),
                            DeviceKindBadge(
                              kind: kind,
                              channelCount: d.channelCount,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              <String>[
                                if (d.macAddress.isNotEmpty) 'MAC: ${d.macAddress}',
                                if (d.serialNumber.isNotEmpty)
                                  'SN: ${d.serialNumber}',
                              ].join('  •  '),
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                        trailing: ElevatedButton(
                          onPressed: () => _selectDiscovered(d),
                          child: const Text('Selecionar'),
                        ),
                        onTap: () => _selectDiscovered(d),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

