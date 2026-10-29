import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmeye_local_pro/data/network/playback_proxy_server.dart';
import 'package:xmeye_local_pro/data/network/talk_intercom_service.dart';
import 'package:xmeye_local_pro/data/protocol/g711_codec.dart';
import 'package:xmeye_local_pro/data/protocol/xiongmai_demuxer.dart';
import 'package:xmeye_local_pro/domain/entities/device_entity.dart';
import 'package:xmeye_local_pro/presentation/widgets/playback_timeline_logic.dart';

void main() {
  group('G711Codec & Xiongmai 0xFA Audio Protocol Tests', () {
    test('G.711 A-law encode and decode round-trip preserves signal polarity and amplitude', () {
      // Gera 320 amostras (640 bytes = 40ms @ 8kHz) com onda senoidal / rampa
      final Uint8List pcm16 = Uint8List(640);
      final ByteData view = ByteData.sublistView(pcm16);
      for (int i = 0; i < 320; i++) {
        final int sample = ((i - 160) * 150).clamp(-32000, 32000);
        view.setInt16(i * 2, sample, Endian.little);
      }

      final Uint8List alaw = G711Codec.encodePcm16ToALaw(pcm16);
      expect(alaw.length, equals(320));

      final Uint8List decodedPcm = G711Codec.decodeALawToPcm16(alaw);
      expect(decodedPcm.length, equals(640));

      final ByteData decodedView = ByteData.sublistView(decodedPcm);
      for (int i = 0; i < 320; i++) {
        final int orig = view.getInt16(i * 2, Endian.little);
        final int dec = decodedView.getInt16(i * 2, Endian.little);
        // Quantização logarítmica G.711 tem margem ~5% em amplitudes médias/altas
        expect((orig - dec).abs(), lessThanOrEqualTo(1600));
      }
    });

    test('G711Codec strips 4-byte Hisilicon subheader when present', () {
      final Uint8List rawAlaw = Uint8List.fromList(
        List<int>.generate(160, (int i) => 0xD5),
      );
      final BytesBuilder withHiHeader = BytesBuilder()
        ..add(const <int>[0x00, 0x01, 0x50, 0x00]) // 0x50 = 80 words = 160 bytes
        ..add(rawAlaw);

      final Uint8List stripped =
          G711Codec.stripHisiliconSubheader(withHiHeader.toBytes());
      expect(stripped.length, equals(160));
    });

    test('buildXiongmaiAudioFrame builds exact 8-byte 0xFA header + G.711A payload', () {
      final Uint8List pcmChunk = Uint8List(640);
      final Uint8List xmFrame =
          G711Codec.encodePcm16ToXiongmaiG711aFrame(pcmChunk);

      // 8 bytes de cabeçalho + 320 bytes G.711A = 328 bytes
      expect(xmFrame.length, equals(328));
      expect(xmFrame.sublist(0, 8), equals(const <int>[
        0x00,
        0x00,
        0x01,
        0xFA,
        0x0E,
        0x02,
        0x40, // 320 & 0xFF
        0x01, // (320 >> 8) & 0xFF
      ]));
    });

    test('XiongmaiDemuxer extracts 0xFA audio frames alongside video frames', () {
      final Uint8List pcmChunk = Uint8List(640);
      final Uint8List xmAudio =
          G711Codec.encodePcm16ToXiongmaiG711aFrame(pcmChunk);

      final XiongmaiDemuxer demuxer = XiongmaiDemuxer();
      final List<XiongmaiFrame> frames = demuxer.pushChunk(xmAudio);

      expect(frames.length, equals(1));
      expect(frames.first.isAudio, isTrue);
      expect(frames.first.isVideo, isFalse);
      expect(frames.first.audioCodecId, equals(0x0E));
      expect(frames.first.audioSampleRate, equals(8000));
      expect(frames.first.data.length, equals(320));
    });

    test('TalkIntercomService builds exact libFunSDK.so AcrossStart/Claim/AcrossStop and PauseUpload/ResumeUpload bodies', () {
      final Map<String, dynamic> ipcStart =
          TalkIntercomService.buildTalkControlBody(
            sessionHex: '0x00000090',
            action: 'AcrossStart',
            channelIndex: 2,
            mode: TalkTargetMode.ipcChannel,
          );
      final Map<String, dynamic> ipcTalkObj =
          ipcStart['OPTalk'] as Map<String, dynamic>;
      expect(ipcTalkObj['Action'], equals('AcrossStart'));
      expect(ipcTalkObj['Channel'], equals(2));
      expect(ipcTalkObj['AudioFormat'], equals(TalkIntercomService.funSdkAudioFormat));

      final Map<String, dynamic> broadcastStart =
          TalkIntercomService.buildTalkControlBody(
            sessionHex: '0x00000090',
            action: 'AcrossStart',
            channelIndex: 0,
            mode: TalkTargetMode.broadcast,
          );
      expect(
        (broadcastStart['OPTalk'] as Map<String, dynamic>)['Channel'],
        equals(-1),
      );

      final Map<String, dynamic> nvrStart =
          TalkIntercomService.buildTalkControlBody(
            sessionHex: '0x00000090',
            action: 'Start',
            channelIndex: 2,
            mode: TalkTargetMode.nvrDevice,
          );
      expect(
        (nvrStart['OPTalk'] as Map<String, dynamic>).containsKey('Channel'),
        isFalse,
      );

      final Map<String, dynamic> pauseUpload =
          TalkIntercomService.buildUploadStateBody(
            sessionHex: '0x00000090',
            transmitting: true,
          );
      expect(
        (pauseUpload['OPTalk'] as Map<String, dynamic>)['Action'],
        equals('PauseUpload'),
      );

      final Map<String, dynamic> resumeUpload =
          TalkIntercomService.buildUploadStateBody(
            sessionHex: '0x00000090',
            transmitting: false,
          );
      expect(
        (resumeUpload['OPTalk'] as Map<String, dynamic>)['Action'],
        equals('ResumeUpload'),
      );

      expect(
        TalkIntercomService.headerChannelByteForMode(
          channelIndex: 3,
          mode: TalkTargetMode.ipcChannel,
        ),
        equals(3),
      );
      expect(
        TalkIntercomService.headerChannelByteForMode(
          channelIndex: 3,
          mode: TalkTargetMode.broadcast,
        ),
        equals(0xFF),
      );
      expect(
        TalkIntercomService.headerChannelByteForMode(
          channelIndex: 3,
          mode: TalkTargetMode.nvrDevice,
        ),
        equals(0),
      );
    });
  });

  group('PlaybackTimelineLogic & Precision Seek Tests', () {
    final RecordingSegment continuousHour = RecordingSegment(
      channel: 0,
      fileName: '/idea0/cont_0700_0800[R].h264',
      beginTime: DateTime(2026, 10, 28, 7, 0, 0),
      endTime: DateTime(2026, 10, 28, 8, 0, 0),
      fileLengthKb: 250000,
    );

    final RecordingSegment motionClip = RecordingSegment(
      channel: 0,
      fileName: '/idea0/motion_0746_0748[M].h264',
      beginTime: DateTime(2026, 10, 28, 7, 46, 0),
      endTime: DateTime(2026, 10, 28, 7, 48, 30),
      fileLengthKb: 12400,
    );

    test('resolveBestSegmentAtTime prioritizes specific Motion event over 1h Continuous background', () {
      final List<RecordingSegment> segments = <RecordingSegment>[
        continuousHour,
        motionClip,
      ];

      final DateTime target = DateTime(2026, 10, 28, 7, 47, 1);
      final RecordingSegment? pickedAll =
          PlaybackTimelineLogic.resolveBestSegmentAtTime(
            target,
            segments,
            filterTypeIndex: 0,
          );
      expect(pickedAll?.fileName, equals(motionClip.fileName));

      // Se o filtro for explicitamente Contínuo (2), respeita o filtro ativo
      final RecordingSegment? pickedContinuous =
          PlaybackTimelineLogic.resolveBestSegmentAtTime(
            target,
            segments,
            filterTypeIndex: 2,
          );
      expect(pickedContinuous?.fileName, equals(continuousHour.fileName));
    });

    test('sortSegmentsForTimelinePaint orders Continuous first and Motion/Alarm on top', () {
      final List<RecordingSegment> sorted =
          PlaybackTimelineLogic.sortSegmentsForTimelinePaint(<RecordingSegment>[
            motionClip,
            continuousHour,
          ]);
      expect(sorted.first.fileName, equals(continuousHour.fileName));
      expect(sorted.last.fileName, equals(motionClip.fileName));
    });

    test('stabilizeReleaseTime anchors to pre-lift sample and discards finger-lift roll', () {
      final DateTime aimedTime = DateTime(2026, 10, 28, 7, 47, 1);
      final DateTime fingerLiftJitterTime = DateTime(2026, 10, 28, 7, 48, 15);

      final List<({int elapsedMs, DateTime time})> samples =
          <({int elapsedMs, DateTime time})>[
            (elapsedMs: 100, time: DateTime(2026, 10, 28, 7, 46, 30)),
            (elapsedMs: 420, time: aimedTime),
            (elapsedMs: 510, time: aimedTime),
            // Nos últimos 30ms antes de soltar (540ms), o dedo rolou ao desencostar da tela:
            (elapsedMs: 540, time: fingerLiftJitterTime),
          ];

      final DateTime stabilized = PlaybackTimelineLogic.stabilizeReleaseTime(
        currentNeedle: fingerLiftJitterTime,
        recentSamples: samples,
        releaseElapsedMs: 545,
        lookbackWindowMs: 85,
      );

      expect(stabilized, equals(aimedTime));
    });

    test('computeAdaptiveScrubDeltaMs dampens slow movements for exact-second precision', () {
      // 1 pixel de movimento lento (< 1.6px) recebe amortecimento 0.45x
      final int slowDeltaMs =
          PlaybackTimelineLogic.computeAdaptiveScrubDeltaMs(
            dx: -1.0,
            visibleDurationSeconds: 3600.0,
            renderWidth: 360.0,
          );
      // Sem damping seria 10.000ms (10s); com damping 0.45x é 4.500ms (4.5s)
      expect(slowDeltaMs, equals(4500));

      // Movimento rápido (10px) usa escala 1.0x completa
      final int fastDeltaMs =
          PlaybackTimelineLogic.computeAdaptiveScrubDeltaMs(
            dx: -10.0,
            visibleDurationSeconds: 3600.0,
            renderWidth: 360.0,
          );
      expect(fastDeltaMs, equals(100000));
    });

    test('PlaybackProxyServer stop increments sessionGeneration safely without throwing', () async {
      final PlaybackProxyServer proxy = PlaybackProxyServer();
      final int gen0 = proxy.sessionGeneration;
      await proxy.stop();
      expect(proxy.sessionGeneration, greaterThan(gen0));
    });
  });
}
