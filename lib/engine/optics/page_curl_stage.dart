import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

/// Impeller 120Hz 3D Page-Curl Stage using `shaders/page_curl.frag`.
/// Captures current & next page widgets into GPU textures during a page turn
/// and drives the cylinder deformation shader smoothly.
class PageCurlStage extends StatefulWidget {
  final Widget currentPage;
  final Widget nextPage;
  final double progress; // 0.0 = flat, 1.0 = turned
  final bool isTurning;

  const PageCurlStage({
    super.key,
    required this.currentPage,
    required this.nextPage,
    required this.progress,
    required this.isTurning,
  });

  @override
  State<PageCurlStage> createState() => _PageCurlStageState();
}

class _PageCurlStageState extends State<PageCurlStage> {
  ui.FragmentProgram? _program;
  final GlobalKey _frontKey = GlobalKey();
  final GlobalKey _backKey = GlobalKey();
  ui.Image? _frontTex;
  ui.Image? _backTex;
  bool _capturing = false;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final prog = await ui.FragmentProgram.fromAsset('shaders/page_curl.frag');
      if (mounted) {
        setState(() => _program = prog);
      }
    } catch (_) {
      // Fallback gracefully in headless test environments
    }
  }

  @override
  void didUpdateWidget(covariant PageCurlStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isTurning && !oldWidget.isTurning) {
      _captureTextures();
    } else if (!widget.isTurning && oldWidget.isTurning) {
      _disposeTextures();
    }
  }

  Future<void> _captureTextures() async {
    if (_capturing) return;
    _capturing = true;
    try {
      final frontBoundary =
          _frontKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      final backBoundary =
          _backKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (frontBoundary != null && backBoundary != null) {
        final dpr = MediaQuery.of(context).devicePixelRatio.clamp(1.0, 2.0);
        final fImg = await frontBoundary.toImage(pixelRatio: dpr);
        final bImg = await backBoundary.toImage(pixelRatio: dpr);
        if (mounted && widget.isTurning) {
          _disposeTextures();
          setState(() {
            _frontTex = fImg;
            _backTex = bImg;
          });
        } else {
          fImg.dispose();
          bImg.dispose();
        }
      }
    } catch (_) {
      // Ignore capture race on fast page turns
    } finally {
      _capturing = false;
    }
  }

  void _disposeTextures() {
    _frontTex?.dispose();
    _backTex?.dispose();
    _frontTex = null;
    _backTex = null;
  }

  @override
  void dispose() {
    _disposeTextures();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showShader = widget.isTurning &&
        widget.progress > 0.005 &&
        _program != null &&
        _frontTex != null &&
        _backTex != null;

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          key: _backKey,
          child: widget.nextPage,
        ),
        RepaintBoundary(
          key: _frontKey,
          child: widget.currentPage,
        ),
        if (showShader)
          IgnorePointer(
            child: CustomPaint(
              painter: _PageCurlShaderPainter(
                shader: _program!.fragmentShader(),
                frontTex: _frontTex!,
                backTex: _backTex!,
                progress: widget.progress,
              ),
            ),
          ),
      ],
    );
  }
}

class _PageCurlShaderPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final ui.Image frontTex;
  final ui.Image backTex;
  final double progress;

  const _PageCurlShaderPainter({
    required this.shader,
    required this.frontTex,
    required this.backTex,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, progress.clamp(0.0, 1.0));
    shader.setFloat(3, 0.12); // subtle curl tilt
    shader.setFloat(4, 0.14); // cylinder radius
    shader.setImageSampler(0, frontTex);
    shader.setImageSampler(1, backTex);

    final paint = Paint()..shader = shader;
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _PageCurlShaderPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.frontTex != frontTex ||
        oldDelegate.backTex != backTex;
  }
}
