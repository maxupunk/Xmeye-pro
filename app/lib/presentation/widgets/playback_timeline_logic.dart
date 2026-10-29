import 'dart:math' as math;

import '../../domain/entities/device_entity.dart';

/// Lógica pura (SOLID / DRY) para cálculos de precisão da linha do tempo de reprodução,
/// resolução de segmentos sobrepostos (Contínuo vs Movimento/Alarme) e estabilização
/// do ponteiro ao soltar o dedo em telas móveis.
class PlaybackTimelineLogic {
  const PlaybackTimelineLogic._();

  /// Verifica se `segment` corresponde ao filtro selecionado na tela:
  /// `0 = Todos`, `1 = Movimento`, `2 = Contínuo`, `3 = Alarme`.
  static bool matchesFilter(RecordingSegment segment, int filterTypeIndex) {
    switch (filterTypeIndex) {
      case 1:
        return segment.isMotion;
      case 2:
        return segment.isRegular;
      case 3:
        return segment.isAlarm;
      default:
        return true;
    }
  }

  /// Prioridade intrínseca do tipo de gravação para desempate em sobreposições
  /// (quando o NVR grava arquivos Contínuos de 1h simultaneamente a eventos de Movimento/Alarme).
  static int segmentPriority(RecordingSegment segment) {
    switch (segment.type) {
      case RecordingType.alarm:
        return 4;
      case RecordingType.motion:
        return 3;
      case RecordingType.manual:
        return 2;
      case RecordingType.regular:
        return 1;
    }
  }

  /// Ordena os segmentos para pintura na régua de modo que `Contínuo` seja desenhado
  /// primeiro (camada de base) e `Movimento` / `Alarme` sejam desenhados por cima,
  /// garantindo visibilidade total dos eventos.
  static List<RecordingSegment> sortSegmentsForTimelinePaint(
    List<RecordingSegment> segments,
  ) {
    if (segments.length <= 1) {
      return segments;
    }
    final List<RecordingSegment> copy = List<RecordingSegment>.from(segments);
    copy.sort((RecordingSegment a, RecordingSegment b) {
      final int prioCmp = segmentPriority(a).compareTo(segmentPriority(b));
      if (prioCmp != 0) {
        return prioCmp;
      }
      return b.duration.compareTo(a.duration);
    });
    return copy;
  }

  /// Resolve o melhor segmento que contém o instante `target`.
  /// Se houver sobreposição (ex: Contínuo + Movimento no mesmo horário), prioriza:
  /// 1. Segmentos que batem com `filterTypeIndex` ativo;
  /// 2. Maior prioridade de evento (`Alarme > Movimento > Manual > Contínuo`);
  /// 3. Segmento mais específico (menor duração).
  static RecordingSegment? resolveBestSegmentAtTime(
    DateTime target,
    List<RecordingSegment> segments, {
    int filterTypeIndex = 0,
  }) {
    RecordingSegment? best;
    for (final RecordingSegment seg in segments) {
      final bool contains =
          (target.isAfter(seg.beginTime) ||
              target.isAtSameMomentAs(seg.beginTime)) &&
          (target.isBefore(seg.endTime) ||
              target.isAtSameMomentAs(seg.endTime));
      if (!contains) {
        continue;
      }
      if (best == null ||
          _isCandidateBetter(
            candidate: seg,
            currentBest: best,
            filterTypeIndex: filterTypeIndex,
          )) {
        best = seg;
      }
    }
    return best;
  }

  static bool _isCandidateBetter({
    required RecordingSegment candidate,
    required RecordingSegment currentBest,
    required int filterTypeIndex,
  }) {
    if (filterTypeIndex != 0) {
      final bool candMatches = matchesFilter(candidate, filterTypeIndex);
      final bool bestMatches = matchesFilter(currentBest, filterTypeIndex);
      if (candMatches != bestMatches) {
        return candMatches;
      }
    }
    final int candPrio = segmentPriority(candidate);
    final int bestPrio = segmentPriority(currentBest);
    if (candPrio != bestPrio) {
      return candPrio > bestPrio;
    }
    return candidate.duration < currentBest.duration;
  }

  /// Quando o usuário solta o ponteiro em uma lacuna sem gravação, encontra o segmento
  /// mais próximo (priorizando o próximo evento futuro ou o mais próximo no filtro ativo).
  static RecordingSegment? resolveNearestSegment(
    DateTime target,
    List<RecordingSegment> segments, {
    int filterTypeIndex = 0,
  }) {
    if (segments.isEmpty) {
      return null;
    }

    final List<RecordingSegment> filtered = filterTypeIndex == 0
        ? segments
        : segments
              .where((RecordingSegment s) => matchesFilter(s, filterTypeIndex))
              .toList();
    final List<RecordingSegment> pool =
        filtered.isNotEmpty ? filtered : segments;

    RecordingSegment? nextAfter;
    for (final RecordingSegment seg in pool) {
      if (seg.beginTime.isAfter(target)) {
        if (nextAfter == null || seg.beginTime.isBefore(nextAfter.beginTime)) {
          nextAfter = seg;
        }
      }
    }
    if (nextAfter != null) {
      return nextAfter;
    }

    // Caso target esteja após a última gravação do dia, retorna o segmento cujo fim é mais próximo
    RecordingSegment closest = pool.first;
    int minDistanceMs =
        (target.difference(closest.endTime).inMilliseconds).abs();
    for (final RecordingSegment seg in pool) {
      final int dist = (target.difference(seg.endTime).inMilliseconds).abs();
      if (dist < minDistanceMs) {
        minDistanceMs = dist;
        closest = seg;
      }
    }
    return closest;
  }

  /// Calcula o deslocamento em milissegundos para um arraste horizontal de `dx` pixels,
  /// aplicando amortecimento adaptativo de velocidade (fine-scrubbing damping) quando o
  /// usuário move o dedo lentamente para cravar o segundo exato.
  static int computeAdaptiveScrubDeltaMs({
    required double dx,
    required double visibleDurationSeconds,
    required double renderWidth,
  }) {
    final double safeWidth = math.max(1.0, renderWidth);
    final double msPerPixel = (visibleDurationSeconds * 1000.0) / safeWidth;
    final double absDx = dx.abs();

    double damping = 1.0;
    if (absDx < 1.6) {
      damping = 0.45;
    } else if (absDx < 3.8) {
      damping = 0.72;
    }

    return (-dx * msPerPixel * damping).round();
  }

  /// Estabiliza o horário selecionado ao tirar o dedo da tela (`onScaleEnd`),
  /// descartando o micro-deslizamento involuntário dos últimos ~85ms do toque capacitivo.
  static DateTime stabilizeReleaseTime({
    required DateTime currentNeedle,
    required List<({int elapsedMs, DateTime time})> recentSamples,
    required int releaseElapsedMs,
    int lookbackWindowMs = 85,
  }) {
    if (recentSamples.isEmpty) {
      return currentNeedle;
    }

    final int targetTimestampMs = releaseElapsedMs - lookbackWindowMs;
    if (targetTimestampMs <= 0) {
      return recentSamples.first.time;
    }

    ({int elapsedMs, DateTime time})? anchor;
    for (int i = recentSamples.length - 1; i >= 0; i--) {
      final sample = recentSamples[i];
      if (sample.elapsedMs <= targetTimestampMs) {
        anchor = sample;
        break;
      }
    }

    return anchor?.time ?? recentSamples.first.time;
  }

  /// Garante que o horário permaneça dentro dos limites do dia selecionado (`00:00:00` a `23:59:59`).
  static DateTime clampToSelectedDate(DateTime target, DateTime selectedDate) {
    final DateTime dayStart = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      0,
      0,
      0,
    );
    final DateTime dayEnd = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      23,
      59,
      59,
    );
    if (target.isBefore(dayStart)) {
      return dayStart;
    }
    if (target.isAfter(dayEnd)) {
      return dayEnd;
    }
    return target;
  }
}

