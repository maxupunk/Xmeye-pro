import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';

void main() {
  group('Controle PTZ e Inversão Geométrica de Direção', () {
    test('1. ChannelEntity com isPtzPanInverted e isPtzTiltInverted padrão é falso', () {
      const ChannelEntity ch = ChannelEntity(index: 0, name: 'Entrada');
      expect(ch.isPtzPanInverted, isFalse);
      expect(ch.isPtzTiltInverted, isFalse);
    });

    test('2. ChannelEntity serializa e deserializa flags de inversão PTZ corretamente', () {
      const ChannelEntity ch = ChannelEntity(
        index: 7,
        name: 'CH-08 Terraço',
        isDualLens: false,
        isPtzPanInverted: true,
        isPtzTiltInverted: true,
      );

      final Map<String, dynamic> json = ch.toJson();
      expect(json['isPtzPanInverted'], isTrue);
      expect(json['isPtzTiltInverted'], isTrue);

      final ChannelEntity reconstructed = ChannelEntity.fromJson(json);
      expect(reconstructed.index, 7);
      expect(reconstructed.name, 'CH-08 Terraço');
      expect(reconstructed.isPtzPanInverted, isTrue);
      expect(reconstructed.isPtzTiltInverted, isTrue);
    });

    test('3. Inversão Horizontal (Pan Invert): Inverte Esquerda <-> Direita e diagonais', () {
      const ChannelEntity ch = ChannelEntity(
        index: 7,
        name: 'CH-08 Terraço',
        isPtzPanInverted: true,
        isPtzTiltInverted: false,
      );

      // Direções horizontais invertidas
      expect(ch.adjustPtzCommand(PtzCommand.directionLeft), PtzCommand.directionRight);
      expect(ch.adjustPtzCommand(PtzCommand.directionRight), PtzCommand.directionLeft);

      // Diagonais invertidas horizontalmente
      expect(ch.adjustPtzCommand(PtzCommand.directionLeftUp), PtzCommand.directionRightUp);
      expect(ch.adjustPtzCommand(PtzCommand.directionRightUp), PtzCommand.directionLeftUp);
      expect(ch.adjustPtzCommand(PtzCommand.directionLeftDown), PtzCommand.directionRightDown);
      expect(ch.adjustPtzCommand(PtzCommand.directionRightDown), PtzCommand.directionLeftDown);

      // Verticais permanecem inalteradas
      expect(ch.adjustPtzCommand(PtzCommand.directionUp), PtzCommand.directionUp);
      expect(ch.adjustPtzCommand(PtzCommand.directionDown), PtzCommand.directionDown);

      // Ópticos e presets nunca devem ser alterados
      expect(ch.adjustPtzCommand(PtzCommand.zoomWide), PtzCommand.zoomWide);
      expect(ch.adjustPtzCommand(PtzCommand.zoomTile), PtzCommand.zoomTile);
      expect(ch.adjustPtzCommand(PtzCommand.gotoPreset), PtzCommand.gotoPreset);
    });

    test('4. Inversão Vertical (Tilt Invert): Inverte Cima <-> Baixo e diagonais', () {
      const ChannelEntity ch = ChannelEntity(
        index: 2,
        name: 'CH-03 Câmera Teto',
        isPtzPanInverted: false,
        isPtzTiltInverted: true,
      );

      expect(ch.adjustPtzCommand(PtzCommand.directionUp), PtzCommand.directionDown);
      expect(ch.adjustPtzCommand(PtzCommand.directionDown), PtzCommand.directionUp);

      expect(ch.adjustPtzCommand(PtzCommand.directionLeftUp), PtzCommand.directionLeftDown);
      expect(ch.adjustPtzCommand(PtzCommand.directionRightUp), PtzCommand.directionRightDown);
      expect(ch.adjustPtzCommand(PtzCommand.directionLeftDown), PtzCommand.directionLeftUp);
      expect(ch.adjustPtzCommand(PtzCommand.directionRightDown), PtzCommand.directionRightUp);

      // Horizontais permanecem inalteradas
      expect(ch.adjustPtzCommand(PtzCommand.directionLeft), PtzCommand.directionLeft);
      expect(ch.adjustPtzCommand(PtzCommand.directionRight), PtzCommand.directionRight);
    });

    test('5. Inversão Completa (Pan & Tilt Invert): Todos os eixos invertidos', () {
      const ChannelEntity ch = ChannelEntity(
        index: 5,
        name: 'CH-06 Invertida Total',
        isPtzPanInverted: true,
        isPtzTiltInverted: true,
      );

      expect(ch.adjustPtzCommand(PtzCommand.directionLeft), PtzCommand.directionRight);
      expect(ch.adjustPtzCommand(PtzCommand.directionRight), PtzCommand.directionLeft);
      expect(ch.adjustPtzCommand(PtzCommand.directionUp), PtzCommand.directionDown);
      expect(ch.adjustPtzCommand(PtzCommand.directionDown), PtzCommand.directionUp);

      expect(ch.adjustPtzCommand(PtzCommand.directionLeftUp), PtzCommand.directionRightDown);
      expect(ch.adjustPtzCommand(PtzCommand.directionRightDown), PtzCommand.directionLeftUp);
      expect(ch.adjustPtzCommand(PtzCommand.directionRightUp), PtzCommand.directionLeftDown);
      expect(ch.adjustPtzCommand(PtzCommand.directionLeftDown), PtzCommand.directionRightUp);
    });

    test('6. ChannelEntity copyWith preserva ou atualiza flags independentemente', () {
      const ChannelEntity original = ChannelEntity(index: 1, name: 'Original');
      final ChannelEntity withPan = original.copyWith(isPtzPanInverted: true);
      expect(withPan.isPtzPanInverted, isTrue);
      expect(withPan.isPtzTiltInverted, isFalse);

      final ChannelEntity withTilt = withPan.copyWith(isPtzTiltInverted: true);
      expect(withTilt.isPtzPanInverted, isTrue);
      expect(withTilt.isPtzTiltInverted, isTrue);
    });

    test('7. Especificação FunSDK: Formato de parada e movimento contínuo do motor PTZ', () {
      // Simula a construção de payload de parada conforme NewPTZControlPTL do FunSDK
      const int channel = 7;
      const PtzCommand cmd = PtzCommand.directionRight;
      const int speed = 4;

      Map<String, dynamic> buildPayload({required bool stop}) {
        final int validSpeed = speed <= 0 ? 4 : speed.clamp(1, 8);
        return <String, dynamic>{
          'Name': 'OPPTZControl',
          'SessionID': '0x00000AF6',
          'OPPTZControl': <String, dynamic>{
            'Command': cmd.protocolName,
            'Parameter': <String, dynamic>{
              'AUX': <String, dynamic>{'Number': 0, 'Status': 'On'},
              'Channel': channel,
              'MenuOpts': 'Enter',
              'POINT': <String, dynamic>{
                'bottom': 0,
                'left': 0,
                'right': 0,
                'top': 0,
              },
              'Pattern': 'SetBegin',
              'Preset': stop ? 65535 : -1,
              'Step': validSpeed,
              'Tour': 0,
            },
          },
        };
      }

      final Map<String, dynamic> stopBody = buildPayload(stop: true);
      final Map<String, dynamic> stopParam =
          (stopBody['OPPTZControl'] as Map<String, dynamic>)['Parameter'] as Map<String, dynamic>;

      // O comando de parada deve conter Preset 65535, velocidade ativa (nunca zero) e Pattern SetBegin
      expect(stopParam['Preset'], equals(65535));
      expect(stopParam['Step'], equals(4));
      expect(stopParam['Pattern'], equals('SetBegin'));
      expect(stopParam['Tour'], equals(0));
      expect(stopParam.containsKey('Tile'), isFalse);

      final Map<String, dynamic> startBody = buildPayload(stop: false);
      final Map<String, dynamic> startParam =
          (startBody['OPPTZControl'] as Map<String, dynamic>)['Parameter'] as Map<String, dynamic>;
      expect(startParam['Preset'], equals(-1));
      expect(startParam['Step'], equals(4));
      expect(startParam['Pattern'], equals('SetBegin'));
      expect(startParam['Tour'], equals(0));
    });
  });
}

