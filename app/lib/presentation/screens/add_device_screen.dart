import 'package:flutter/material.dart';

import '../../core/theme/xmeye_theme.dart';
import '../../core/utils/result.dart';
import '../../data/network/dvrip_client.dart';
import '../../data/network/lan_discovery_service.dart';
import '../../domain/entities/app_settings_entity.dart';
import '../../domain/entities/device_entity.dart';
import '../../domain/repositories/i_device_repository.dart';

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

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    final DeviceEntity? dev = widget.existingDevice;
    _nameCtrl = TextEditingController(text: dev?.name ?? 'Dispositivo Local');
    _hostCtrl = TextEditingController(text: dev?.host ?? '');
    _tcpPortCtrl = TextEditingController(
      text: (dev?.tcpPort ?? 34567).toString(),
    );
    _rtspPortCtrl = TextEditingController(
      text: (dev?.rtspPort ?? 554).toString(),
    );
    _userCtrl = TextEditingController(text: dev?.username ?? 'admin');
    _passCtrl = TextEditingController(text: dev?.password ?? '');
  }

  @override
  void dispose() {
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

  void _selectDiscovered(DiscoveredDevice d) {
    setState(() {
      _nameCtrl.text = d.hostName;
      _hostCtrl.text = d.hostIp;
      _tcpPortCtrl.text = d.tcpPort.toString();
      _tabController.animateTo(0);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Dispositivo ${d.hostName} (${d.hostIp}) selecionado. Informe usuário/senha e clique em Confirmar.',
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
                      : 'Encontrados ${_discoveredDevices.length} dispositivos na sub-rede local',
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
                    final bool isMultiChannel = d.channelCount > 1;
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isMultiChannel
                              ? XmeyeColors.primary
                              : XmeyeColors.onlineBlue,
                          foregroundColor: Colors.white,
                          child: Icon(
                            isMultiChannel ? Icons.dns : Icons.videocam,
                          ),
                        ),
                        title: Text(
                          '${d.hostName} (${d.hostIp}:${d.tcpPort})',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          'Canais: ${d.channelCount}  •  MAC: ${d.macAddress}  •  SN: ${d.serialNumber}',
                          style: const TextStyle(fontSize: 12),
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

