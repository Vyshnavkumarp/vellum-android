import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../data/database/vellum_database.dart';

enum StylusBrushType {
  pen,
  highlighter,
  marker,
}

class StylusConfig {
  final bool enabled;
  final bool palmRejection;
  final StylusBrushType brushType;
  final Color color;
  final double strokeWidth;

  const StylusConfig({
    this.enabled = false,
    this.palmRejection = false,
    this.brushType = StylusBrushType.pen,
    this.color = const Color(0xFF1E293B),
    this.strokeWidth = 3.0,
  });

  StylusConfig copyWith({
    bool? enabled,
    bool? palmRejection,
    StylusBrushType? brushType,
    Color? color,
    double? strokeWidth,
  }) {
    return StylusConfig(
      enabled: enabled ?? this.enabled,
      palmRejection: palmRejection ?? this.palmRejection,
      brushType: brushType ?? this.brushType,
      color: color ?? this.color,
      strokeWidth: strokeWidth ?? this.strokeWidth,
    );
  }
}

typedef OnNormalizedStrokeCompleted = void Function(
  List<NormalizedInkPoint> points,
  Color color,
  double strokeWidth,
  StylusBrushType brushType,
);

/// Renders persisted normalized [0, 1] vector ink strokes and hosts either
/// the native Android `androidx.ink` front-buffered PlatformView or a
/// low-latency Flutter pointer fallback.
class VellumInkCanvas extends StatefulWidget {
  final List<InkStroke> persistedStrokes;
  final StylusConfig config;
  final OnNormalizedStrokeCompleted onStrokeCompleted;

  const VellumInkCanvas({
    super.key,
    required this.persistedStrokes,
    required this.config,
    required this.onStrokeCompleted,
  });

  @override
  State<VellumInkCanvas> createState() => _VellumInkCanvasState();
}

class _VellumInkCanvasState extends State<VellumInkCanvas> {
  MethodChannel? _inkChannel;
  final List<NormalizedInkPoint> _liveStroke = [];

  @override
  void didUpdateWidget(covariant VellumInkCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_inkChannel != null &&
        (oldWidget.config.color != widget.config.color ||
            oldWidget.config.strokeWidth != widget.config.strokeWidth ||
            oldWidget.config.brushType != widget.config.brushType ||
            oldWidget.config.palmRejection != widget.config.palmRejection)) {
      _inkChannel!.invokeMethod('updateBrush', {
        'colorArgb': widget.config.color.toARGB32(),
        'strokeWidth': widget.config.strokeWidth,
        'brushType': widget.config.brushType.name,
        'palmRejection': widget.config.palmRejection,
      });
    }
  }

  void _onPlatformViewCreated(int viewId) {
    _inkChannel = MethodChannel('com.vellum.reader/ink_view_$viewId');
    _inkChannel!.setMethodCallHandler((call) async {
      if (call.method == 'onStrokeFinished') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final rawPoints = (args['points'] as List<dynamic>)
            .map((e) => NormalizedInkPoint.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        if (rawPoints.isNotEmpty) {
          widget.onStrokeCompleted(
            rawPoints,
            Color((args['colorArgb'] as num).toInt()),
            (args['strokeWidth'] as num).toDouble(),
            StylusBrushType.values.firstWhere(
              (b) => b.name == args['brushType'],
              orElse: () => StylusBrushType.pen,
            ),
          );
        }
      }
    });
  }

  bool _acceptPointer(PointerEvent event) {
    if (!widget.config.palmRejection) return true;
    return event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus ||
        event.kind == PointerDeviceKind.mouse;
  }

  void _recordPoint(Offset localPos, Size size, double pressure) {
    if (size.width <= 0 || size.height <= 0) return;
    _liveStroke.add(NormalizedInkPoint(
      x: (localPos.dx / size.width).clamp(0.0, 1.0),
      y: (localPos.dy / size.height).clamp(0.0, 1.0),
      pressure: pressure.clamp(0.1, 1.0),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Committed normalized vector ink strokes (scales identically across all screen sizes)
            IgnorePointer(
              child: CustomPaint(
                painter: _VectorInkPainter(
                  strokes: widget.persistedStrokes,
                  livePoints: _liveStroke,
                  liveConfig: widget.config,
                ),
              ),
            ),

            // Active drawing surface when stylus mode is enabled
            if (widget.config.enabled)
              if (!kIsWeb && Platform.isAndroid)
                AndroidView(
                  viewType: 'com.vellum.reader/ink_view',
                  creationParams: {
                    'colorArgb': widget.config.color.toARGB32(),
                    'strokeWidth': widget.config.strokeWidth,
                    'brushType': widget.config.brushType.name,
                    'palmRejection': widget.config.palmRejection,
                  },
                  creationParamsCodec: const StandardMessageCodec(),
                  onPlatformViewCreated: _onPlatformViewCreated,
                )
              else
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) {
                    if (!_acceptPointer(e)) return;
                    setState(() {
                      _liveStroke.clear();
                      _recordPoint(e.localPosition, size, e.pressure);
                    });
                  },
                  onPointerMove: (e) {
                    if (!_acceptPointer(e) || _liveStroke.isEmpty) return;
                    setState(() {
                      _recordPoint(e.localPosition, size, e.pressure);
                    });
                  },
                  onPointerUp: (e) {
                    if (_liveStroke.isEmpty) return;
                    _recordPoint(e.localPosition, size, e.pressure);
                    final completed = List<NormalizedInkPoint>.from(_liveStroke);
                    setState(() => _liveStroke.clear());
                    widget.onStrokeCompleted(
                      completed,
                      widget.config.color,
                      widget.config.strokeWidth,
                      widget.config.brushType,
                    );
                  },
                  onPointerCancel: (_) {
                    setState(() => _liveStroke.clear());
                  },
                ),
          ],
        );
      },
    );
  }
}

class _VectorInkPainter extends CustomPainter {
  final List<InkStroke> strokes;
  final List<NormalizedInkPoint> livePoints;
  final StylusConfig liveConfig;

  const _VectorInkPainter({
    required this.strokes,
    required this.livePoints,
    required this.liveConfig,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      final points = NormalizedInkPoint.decodeList(stroke.pointsJson);
      _drawStroke(
        canvas,
        size,
        points,
        Color(stroke.colorArgb),
        stroke.strokeWidth,
        stroke.brushType,
      );
    }

    if (livePoints.isNotEmpty) {
      _drawStroke(
        canvas,
        size,
        livePoints,
        liveConfig.color,
        liveConfig.strokeWidth,
        liveConfig.brushType.name,
      );
    }
  }

  void _drawStroke(
    Canvas canvas,
    Size size,
    List<NormalizedInkPoint> points,
    Color color,
    double strokeWidth,
    String brushType,
  ) {
    if (points.isEmpty) return;
    final isHighlighter = brushType == 'highlighter';
    final paint = Paint()
      ..color = isHighlighter ? color.withValues(alpha: 0.35) : color
      ..strokeWidth = isHighlighter ? strokeWidth * 3.5 : strokeWidth
      ..strokeCap = isHighlighter ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..blendMode = isHighlighter ? ui.BlendMode.multiply : ui.BlendMode.srcOver;

    if (points.length == 1) {
      final pt = Offset(points.first.x * size.width, points.first.y * size.height);
      canvas.drawPoints(ui.PointMode.points, [pt], paint);
      return;
    }

    final path = Path();
    path.moveTo(points.first.x * size.width, points.first.y * size.height);
    for (var i = 1; i < points.length - 1; i++) {
      final p0 = Offset(points[i].x * size.width, points[i].y * size.height);
      final p1 = Offset(points[i + 1].x * size.width, points[i + 1].y * size.height);
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(points.last.x * size.width, points.last.y * size.height);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _VectorInkPainter oldDelegate) {
    return oldDelegate.strokes != strokes ||
        oldDelegate.livePoints.length != livePoints.length;
  }
}
