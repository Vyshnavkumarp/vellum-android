import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

class ReflowTextBlock {
  final double x;
  final double y;
  final double width;
  final double height;
  final String text;

  const ReflowTextBlock({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.text,
  });
}

typedef _NativeReflowFn = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8> input);
typedef _DartReflowFn = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8> input);
typedef _NativeFreeFn = ffi.Void Function(ffi.Pointer<Utf8> ptr);
typedef _DartFreeFn = void Function(ffi.Pointer<Utf8> ptr);

class PdfReflowEngine {
  static ffi.DynamicLibrary? _lib;
  static _DartReflowFn? _nativeReflow;
  static _DartFreeFn? _nativeFree;
  static bool _ffiChecked = false;

  static void _initFfi() {
    if (_ffiChecked) return;
    _ffiChecked = true;
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        _lib = ffi.DynamicLibrary.open('libvellum_reflow.so');
        _nativeReflow = _lib!
            .lookup<ffi.NativeFunction<_NativeReflowFn>>('vellum_reflow_page')
            .asFunction();
        _nativeFree = _lib!
            .lookup<ffi.NativeFunction<_NativeFreeFn>>('vellum_free_string')
            .asFunction();
      }
    } catch (_) {
      // Native Rust .so not bundled on this target; background Isolate worker is used.
      _lib = null;
    }
  }

  /// Reflows PDF text blocks off the UI thread (Rust FFI when available,
  /// otherwise background Dart Isolate).
  static Future<List<String>> reflowPage(List<ReflowTextBlock> blocks) async {
    if (blocks.isEmpty) return const [];
    _initFfi();

    if (_nativeReflow != null && _nativeFree != null) {
      final buf = StringBuffer();
      for (final b in blocks) {
        final clean = b.text.replaceAll('\n', ' ').replaceAll('\t', ' ');
        buf.writeln('${b.x}\t${b.y}\t${b.width}\t${b.height}\t$clean');
      }
      final inputPtr = buf.toString().toNativeUtf8();
      try {
        final outPtr = _nativeReflow!(inputPtr);
        if (outPtr != ffi.nullptr) {
          final result = outPtr.toDartString();
          _nativeFree!(outPtr);
          return result
              .split('\n\n')
              .where((p) => p.trim().isNotEmpty)
              .toList();
        }
      } finally {
        calloc.free(inputPtr);
      }
    }

    return Isolate.run(() => reflowBlocksSync(blocks));
  }

  /// Pure deterministic reflow algorithm mirroring `rust/vellum_reflow/src/lib.rs`.
  static List<String> reflowBlocksSync(List<ReflowTextBlock> blocks) {
    final body = blocks.where((b) {
      final t = b.text.trim();
      if (t.isEmpty) return false;
      final inHeader = b.y < 0.06 && t.length < 80;
      final inFooter = b.y > 0.93 && t.length < 80;
      return !(inHeader || inFooter);
    }).toList();

    if (body.isEmpty) return const [];

    final leftCount = body
        .where((b) => b.width < 0.48 && (b.x + b.width * 0.5) < 0.48)
        .length;
    final rightCount = body
        .where((b) => b.width < 0.48 && (b.x + b.width * 0.5) >= 0.50)
        .length;

    final isTwoColumn = leftCount >= 2 && rightCount >= 2;
    final ordered = <ReflowTextBlock>[];

    if (isTwoColumn) {
      final spanning = <ReflowTextBlock>[];
      final left = <ReflowTextBlock>[];
      final right = <ReflowTextBlock>[];

      for (final b in body) {
        if (b.width >= 0.55) {
          spanning.add(b);
        } else if ((b.x + b.width * 0.5) < 0.49) {
          left.add(b);
        } else {
          right.add(b);
        }
      }

      spanning.sort((a, b) => a.y.compareTo(b.y));
      left.sort((a, b) => a.y.compareTo(b.y));
      right.sort((a, b) => a.y.compareTo(b.y));

      ordered
        ..addAll(spanning)
        ..addAll(left)
        ..addAll(right);
    } else {
      ordered.addAll(body);
      ordered.sort((a, b) {
        if ((a.y - b.y).abs() < 0.012) {
          return a.x.compareTo(b.x);
        }
        return a.y.compareTo(b.y);
      });
    }

    final paragraphs = <String>[];
    final current = StringBuffer();
    double? prevY;
    double prevH = 0.02;

    for (final b in ordered) {
      final line = b.text.trim();
      final newPara = prevY != null &&
          (b.y - prevY) > ((prevH * 1.9) > 0.032 ? (prevH * 1.9) : 0.032);

      if (newPara && current.isNotEmpty) {
        paragraphs.add(current.toString().trim());
        current.clear();
      }

      final curStr = current.toString();
      if (curStr.endsWith('-') && !curStr.endsWith('--')) {
        final trimmed = curStr.substring(0, curStr.length - 1);
        current
          ..clear()
          ..write(trimmed)
          ..write(line);
      } else {
        if (current.isNotEmpty) current.write(' ');
        current.write(line);
      }

      prevY = b.y;
      prevH = b.height < 0.015 ? 0.015 : b.height;
    }

    if (current.toString().trim().isNotEmpty) {
      paragraphs.add(current.toString().trim());
    }

    return paragraphs;
  }
}
