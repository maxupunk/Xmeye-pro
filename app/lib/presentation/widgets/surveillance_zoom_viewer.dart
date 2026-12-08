import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/xmeye_theme.dart';

/// Componente reutilizável de zoom digital profissional para monitoramento e playback.
///
/// Características de usabilidade CCTV:
/// - Mobile: Gesto de pinça com dois dedos (Pinch-to-Zoom) e arraste (Pan) da imagem ampliada.
/// - Desktop: Roda do mouse (Mouse Wheel Scroll) para aproximação/afastamento focal e arraste com clique.
/// - Toque duplo / Duplo clique: Restaura instantaneamente para 1.0x se houver zoom, ou executa a ação padrão.
/// - Swipe horizontal com 1 dedo em 1.0x: Dispara [onSwipeLeft] / [onSwipeRight] sem conflitar com a pinça.
/// - Badge visual CCTV: Exibe a ampliação atual (ex: 2.5x) e botão rápido de redefinição para 1.0x.
class SurveillanceZoomViewer extends StatefulWidget {
  final Widget child;
  final double minScale;
  final double maxScale;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTapDefault;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;
  final ValueChanged<double>? onScaleChanged;
  final bool enabled;
  final bool showBadge;
  final Alignment badgeAlignment;

  const SurveillanceZoomViewer({
    super.key,
    required this.child,
    this.minScale = 1.0,
    this.maxScale = 5.0,
    this.onTap,
    this.onDoubleTapDefault,
    this.onSwipeLeft,
    this.onSwipeRight,
    this.onScaleChanged,
    this.enabled = true,
    this.showBadge = true,
    this.badgeAlignment = Alignment.topCenter,
  });

  /// Calcula a nova [Matrix4] para zoom centrado em [focalPoint] garantindo que o quadro
  /// nunca exponha bordas vazias fora de [viewportSize].
  static Matrix4 computeZoomMatrix({
    required Matrix4 currentMatrix,
    required double targetScale,
    required Offset focalPoint,
    required Size viewportSize,
    double minScale = 1.0,
    double maxScale = 5.0,
  }) {
    final double clampedScale = targetScale.clamp(minScale, maxScale);
    if (clampedScale <= minScale + 0.005) {
      return Matrix4.identity();
    }

    final double currentScale = currentMatrix.getMaxScaleOnAxis();
    final double safeCurrentScale = currentScale <= 0 ? 1.0 : currentScale;
    final double currentTx = currentMatrix.entry(0, 3);
    final double currentTy = currentMatrix.entry(1, 3);

    final double ratio = clampedScale / safeCurrentScale;
    double newTx = focalPoint.dx - ratio * (focalPoint.dx - currentTx);
    double newTy = focalPoint.dy - ratio * (focalPoint.dy - currentTy);

    if (viewportSize.width > 0 && viewportSize.height > 0) {
      final double minTx = -(clampedScale - 1.0) * viewportSize.width;
      final double minTy = -(clampedScale - 1.0) * viewportSize.height;
      newTx = newTx.clamp(minTx, 0.0);
      newTy = newTy.clamp(minTy, 0.0);
    }

    return Matrix4.identity()
      ..setEntry(0, 0, clampedScale)
      ..setEntry(1, 1, clampedScale)
      ..setEntry(0, 3, newTx)
      ..setEntry(1, 3, newTy);
  }

  @override
  State<SurveillanceZoomViewer> createState() => _SurveillanceZoomViewerState();
}

class _SurveillanceZoomViewerState extends State<SurveillanceZoomViewer>
    with SingleTickerProviderStateMixin {
  late final TransformationController _transformationController;
  late final AnimationController _animController;
  Animation<Matrix4>? _matrixAnimation;

  double _currentScale = 1.0;
  bool _isInteracting = false;
  bool _isZoomedAtGestureStart = false;
  bool _hadMultiTouchInGesture = false;
  Offset _accumulatedDragDelta = Offset.zero;
  Offset? _doubleTapLocalPosition;

  @override
  void initState() {
    super.initState();
    _transformationController = TransformationController();
    _transformationController.addListener(_onTransformationChanged);

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    _animController.addListener(() {
      if (_matrixAnimation != null) {
        _transformationController.value = _matrixAnimation!.value;
      }
    });
  }

  @override
  void dispose() {
    _animController.dispose();
    _transformationController.removeListener(_onTransformationChanged);
    _transformationController.dispose();
    super.dispose();
  }

  void _onTransformationChanged() {
    final double scale = _transformationController.value.getMaxScaleOnAxis();
    if ((scale - _currentScale).abs() > 0.001) {
      setState(() => _currentScale = scale);
      widget.onScaleChanged?.call(scale);
    }
  }

  /// Restaura o zoom para 1.0x suavemente ou imediatamente
  void resetZoom({bool animated = true}) {
    if (_currentScale <= widget.minScale + 0.005) {
      _transformationController.value = Matrix4.identity();
      return;
    }

    if (!animated) {
      _transformationController.value = Matrix4.identity();
      setState(() => _currentScale = widget.minScale);
      widget.onScaleChanged?.call(widget.minScale);
      return;
    }

    _animateToMatrix(Matrix4.identity());
  }

  void _animateToMatrix(Matrix4 targetMatrix) {
    _matrixAnimation = Matrix4Tween(
      begin: _transformationController.value,
      end: targetMatrix,
    ).animate(CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
    ));

    _animController.forward(from: 0.0);
  }

  /// Gerencia o zoom focal via scroll da rodinha do mouse no Desktop
  void _handlePointerScroll(
    PointerScrollEvent event,
    BoxConstraints constraints,
  ) {
    if (!widget.enabled) return;

    final double scrollDelta = event.scrollDelta.dy;
    if (scrollDelta == 0) return;

    // Scroll para cima (dy < 0) = Zoom In | Scroll para baixo (dy > 0) = Zoom Out
    final double scaleMultiplier = scrollDelta < 0 ? 1.18 : (1.0 / 1.18);
    final Matrix4 currentMatrix = _transformationController.value;
    final double currentScale = currentMatrix.getMaxScaleOnAxis();
    final double targetScale = (currentScale * scaleMultiplier).clamp(
      widget.minScale,
      widget.maxScale,
    );

    if ((targetScale - currentScale).abs() < 0.001) return;

    if (targetScale <= widget.minScale + 0.01) {
      resetZoom(animated: true);
      return;
    }

    final Matrix4 newMatrix = SurveillanceZoomViewer.computeZoomMatrix(
      currentMatrix: currentMatrix,
      targetScale: targetScale,
      focalPoint: event.localPosition,
      viewportSize: Size(constraints.maxWidth, constraints.maxHeight),
      minScale: widget.minScale,
      maxScale: widget.maxScale,
    );

    _transformationController.value = newMatrix;
  }

  void _handleInteractionStart(ScaleStartDetails details) {
    setState(() => _isInteracting = true);
    _isZoomedAtGestureStart = _currentScale > widget.minScale + 0.05;
    _hadMultiTouchInGesture = details.pointerCount >= 2;
    _accumulatedDragDelta = Offset.zero;
  }

  void _handleInteractionUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2 || (details.scale - 1.0).abs() > 0.02) {
      _hadMultiTouchInGesture = true;
    }
    if (!_isZoomedAtGestureStart && !_hadMultiTouchInGesture) {
      _accumulatedDragDelta += details.focalPointDelta;
    }
  }

  void _handleInteractionEnd(ScaleEndDetails details) {
    setState(() => _isInteracting = false);

    // Se soltou quase em 1.0x após um gesto de pinça, normaliza para 1.0x
    if (_currentScale > widget.minScale &&
        _currentScale < widget.minScale + 0.05) {
      resetZoom(animated: true);
    }

    // Se iniciou em 1.0x, usou apenas 1 dedo e não fez pinça, avalia swipe horizontal
    if (!_isZoomedAtGestureStart &&
        !_hadMultiTouchInGesture &&
        _currentScale <= widget.minScale + 0.05) {
      final double dx = _accumulatedDragDelta.dx;
      final double dy = _accumulatedDragDelta.dy;
      final double vx = details.velocity.pixelsPerSecond.dx;

      if (dx.abs() > dy.abs() * 1.2) {
        if (dx < -45.0 || vx < -220.0) {
          widget.onSwipeLeft?.call();
        } else if (dx > 45.0 || vx > 220.0) {
          widget.onSwipeRight?.call();
        }
      }
    }

    _accumulatedDragDelta = Offset.zero;
    _hadMultiTouchInGesture = false;
  }

  void _onDoubleTap(BoxConstraints constraints) {
    if (_currentScale > widget.minScale + 0.05) {
      resetZoom(animated: true);
      return;
    }

    if (widget.onDoubleTapDefault != null) {
      widget.onDoubleTapDefault!();
      return;
    }

    // Caso não haja ação padrão (ex: Playback), aplica zoom 2.5x no ponto tocado
    final Size viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
    final Offset focal = _doubleTapLocalPosition ??
        Offset(viewportSize.width / 2, viewportSize.height / 2);
    final Matrix4 target = SurveillanceZoomViewer.computeZoomMatrix(
      currentMatrix: _transformationController.value,
      targetScale: (widget.minScale * 2.5).clamp(widget.minScale, widget.maxScale),
      focalPoint: focal,
      viewportSize: viewportSize,
      minScale: widget.minScale,
      maxScale: widget.maxScale,
    );
    _animateToMatrix(target);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTapDefault,
        child: widget.child,
      );
    }

    final bool isZoomed = _currentScale > widget.minScale + 0.02;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return Listener(
          onPointerSignal: (PointerSignalEvent event) {
            if (event is PointerScrollEvent) {
              _handlePointerScroll(event, constraints);
            }
          },
          child: MouseRegion(
            cursor: isZoomed
                ? (_isInteracting
                    ? SystemMouseCursors.grabbing
                    : SystemMouseCursors.grab)
                : SystemMouseCursors.basic,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTap,
                  onDoubleTapDown: (TapDownDetails details) {
                    _doubleTapLocalPosition = details.localPosition;
                  },
                  onDoubleTap: () => _onDoubleTap(constraints),
                  child: InteractiveViewer(
                    transformationController: _transformationController,
                    minScale: widget.minScale,
                    maxScale: widget.maxScale,
                    panEnabled: true,
                    scaleEnabled: true,
                    clipBehavior: Clip.hardEdge,
                    boundaryMargin: EdgeInsets.zero,
                    onInteractionStart: _handleInteractionStart,
                    onInteractionUpdate: _handleInteractionUpdate,
                    onInteractionEnd: _handleInteractionEnd,
                    child: widget.child,
                  ),
                ),

                // Badge OSD de Zoom Digital e Botão de Reset
                if (widget.showBadge && isZoomed)
                  Align(
                    alignment: widget.badgeAlignment,
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => resetZoom(animated: true),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: Colors.white24,
                                width: 0.8,
                              ),
                              boxShadow: const <BoxShadow>[
                                BoxShadow(
                                  color: Colors.black45,
                                  blurRadius: 6,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                const Icon(
                                  Icons.zoom_in_rounded,
                                  color: XmeyeColors.primary,
                                  size: 15,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${_currentScale.toStringAsFixed(1)}x',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.close_rounded,
                                  color: Colors.white.withValues(alpha: 0.85),
                                  size: 14,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
