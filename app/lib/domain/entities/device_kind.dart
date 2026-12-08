/// Categoria funcional de um dispositivo Xiongmai, usada para adaptar textos,
/// ícones e ações da interface (um IPC isolado não deve ser apresentado como NVR).
enum DeviceKind {
  /// Gravador de rede (câmeras IP conectadas a ele).
  nvr('NVR'),

  /// Gravador analógico / híbrido (DVR, HVR, XVR).
  dvr('DVR'),

  /// Câmera IP adicionada diretamente, sem gravador.
  camera('Câmera IP');

  /// Nome curto exibido em badges e legendas.
  final String label;

  const DeviceKind(this.label);

  bool get isRecorder => this != DeviceKind.camera;

  /// Rótulo compacto do botão de configurações remotas.
  String get settingsShortLabel =>
      isRecorder ? 'Config $label' : 'Config Câmera';

  /// Descrição completa das configurações remotas (tooltips e títulos).
  String get settingsTitle =>
      isRecorder ? 'Configurações do $label' : 'Configurações da Câmera';

  /// Deduz a categoria a partir do `DeviceType` reportado no login DVRIP e da
  /// quantidade de canais.
  ///
  /// Observação: `'NVR'` também é o valor padrão quando o gravador não informa o
  /// tipo, por isso um "NVR" de canal único é tratado como câmera — na prática a
  /// experiência de uso (um único fluxo de vídeo) é a de uma câmera.
  static DeviceKind resolve({
    required String deviceType,
    required int channelCount,
  }) {
    final String type = deviceType.trim().toUpperCase();
    if (type.contains('IPC') || type.contains('CAM')) {
      return DeviceKind.camera;
    }
    if (type.contains('DVR') || type.contains('HVR') || type.contains('XVR')) {
      return DeviceKind.dvr;
    }
    return channelCount > 1 ? DeviceKind.nvr : DeviceKind.camera;
  }
}

/// Formata a quantidade de canais com concordância de número ("1 canal", "8 canais").
String formatChannelCount(int count) =>
    count == 1 ? '1 canal' : '$count canais';
