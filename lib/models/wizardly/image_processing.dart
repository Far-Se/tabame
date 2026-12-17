import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

// Pure image operations behind Wizardly's Image Tools. Each top-level function
// is isolate-safe so callers can run it through `compute`.

/// Pixels at or below this alpha count as transparent when trimming.
const int centerImageAlphaThreshold = 8;

class CenterImageJob {
  const CenterImageJob({required this.bytes, required this.aspectRatio});

  final Uint8List bytes;
  final double? aspectRatio;
}

class CenterImageAnalysis {
  const CenterImageAnalysis({
    required this.sourceBytes,
    required this.outputBytes,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.outputWidth,
    required this.outputHeight,
    required this.cropLeft,
    required this.cropTop,
    required this.cropWidth,
    required this.cropHeight,
    required this.outputContentLeft,
    required this.outputContentTop,
    required this.hasVisiblePixels,
    required this.hasTransparentMargin,
    this.error,
  });

  final Uint8List sourceBytes;
  final Uint8List outputBytes;
  final int sourceWidth;
  final int sourceHeight;
  final int outputWidth;
  final int outputHeight;
  final int cropLeft;
  final int cropTop;
  final int cropWidth;
  final int cropHeight;
  final int outputContentLeft;
  final int outputContentTop;
  final bool hasVisiblePixels;
  final bool hasTransparentMargin;
  final String? error;
}

CenterImageAnalysis analyzeCenterImage(CenterImageJob job) {
  final img.Image? source = img.decodeImage(job.bytes);
  if (source == null) {
    return CenterImageAnalysis(
      sourceBytes: job.bytes,
      outputBytes: job.bytes,
      sourceWidth: 0,
      sourceHeight: 0,
      outputWidth: 0,
      outputHeight: 0,
      cropLeft: 0,
      cropTop: 0,
      cropWidth: 0,
      cropHeight: 0,
      outputContentLeft: 0,
      outputContentTop: 0,
      hasVisiblePixels: false,
      hasTransparentMargin: false,
      error: 'Could not decode this PNG.',
    );
  }

  int left = source.width;
  int top = source.height;
  int right = -1;
  int bottom = -1;

  for (int y = 0; y < source.height; y++) {
    for (int x = 0; x < source.width; x++) {
      final img.Pixel pixel = source.getPixel(x, y);
      if (!source.hasAlpha || pixel.a.toDouble() > centerImageAlphaThreshold) {
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }
  }

  if (right < left || bottom < top) {
    return CenterImageAnalysis(
      sourceBytes: job.bytes,
      outputBytes: job.bytes,
      sourceWidth: source.width,
      sourceHeight: source.height,
      outputWidth: source.width,
      outputHeight: source.height,
      cropLeft: 0,
      cropTop: 0,
      cropWidth: 0,
      cropHeight: 0,
      outputContentLeft: 0,
      outputContentTop: 0,
      hasVisiblePixels: false,
      hasTransparentMargin: false,
    );
  }

  final int cropWidth = right - left + 1;
  final int cropHeight = bottom - top + 1;
  final img.Image cropped = img.copyCrop(
    source,
    x: left,
    y: top,
    width: cropWidth,
    height: cropHeight,
  );

  int outputWidth = cropWidth;
  int outputHeight = cropHeight;
  final double? aspectRatio = job.aspectRatio;
  if (aspectRatio != null && aspectRatio > 0) {
    final double cropAspect = cropWidth / cropHeight;
    if (cropAspect >= aspectRatio) {
      outputWidth = cropWidth;
      outputHeight = (cropWidth / aspectRatio).ceil();
    } else {
      outputWidth = (cropHeight * aspectRatio).ceil();
      outputHeight = cropHeight;
    }
  }

  final img.Image output = img.Image(width: outputWidth, height: outputHeight, numChannels: 4);
  img.fill(output, color: img.ColorRgba8(0, 0, 0, 0));
  final int outputContentLeft = (outputWidth - cropWidth) ~/ 2;
  final int outputContentTop = (outputHeight - cropHeight) ~/ 2;
  img.compositeImage(output, cropped, dstX: outputContentLeft, dstY: outputContentTop);

  return CenterImageAnalysis(
    sourceBytes: job.bytes,
    outputBytes: Uint8List.fromList(img.encodePng(output)),
    sourceWidth: source.width,
    sourceHeight: source.height,
    outputWidth: outputWidth,
    outputHeight: outputHeight,
    cropLeft: left,
    cropTop: top,
    cropWidth: cropWidth,
    cropHeight: cropHeight,
    outputContentLeft: outputContentLeft,
    outputContentTop: outputContentTop,
    hasVisiblePixels: true,
    hasTransparentMargin: left > 0 || top > 0 || right < source.width - 1 || bottom < source.height - 1,
  );
}

// ── Split ───────────────────────────────────────────────────────────────────

const Set<String> splitImageExtensions = <String>{'.png', '.jpg', '.jpeg', '.bmp', '.gif'};

class SplitImageInfo {
  const SplitImageInfo({required this.width, required this.height, this.error});

  final int width;
  final int height;
  final String? error;
}

class SplitImageJob {
  const SplitImageJob({
    required this.bytes,
    required this.rowCuts,
    required this.columnCuts,
    required this.extension,
  });

  final Uint8List bytes;
  final List<int> rowCuts;
  final List<int> columnCuts;
  final String extension;
}

class SplitImageResult {
  const SplitImageResult({required this.tiles, this.error});

  final List<Uint8List> tiles;
  final String? error;
}

SplitImageInfo inspectSplitImage(Uint8List bytes) {
  final img.Image? decoded = img.decodeImage(bytes);
  if (decoded == null) return const SplitImageInfo(width: 0, height: 0, error: 'Could not decode this image.');
  final img.Image image = decoded.getFrame(0);
  return SplitImageInfo(width: image.width, height: image.height);
}

SplitImageResult splitImageIntoTiles(SplitImageJob job) {
  final img.Image? decoded = img.decodeImage(job.bytes);
  if (decoded == null) return const SplitImageResult(tiles: <Uint8List>[], error: 'Could not decode this image.');
  final img.Image source = decoded.getFrame(0);
  if (!splitImageExtensions.contains(job.extension)) {
    return const SplitImageResult(tiles: <Uint8List>[], error: 'This image format is not supported for export.');
  }
  if (!_validSplitCuts(job.rowCuts, source.height) || !_validSplitCuts(job.columnCuts, source.width)) {
    return const SplitImageResult(tiles: <Uint8List>[], error: 'The split grid is invalid.');
  }

  final List<Uint8List> tiles = <Uint8List>[];
  for (int row = 0; row < job.rowCuts.length - 1; row++) {
    final int top = job.rowCuts[row];
    final int bottom = job.rowCuts[row + 1];
    for (int column = 0; column < job.columnCuts.length - 1; column++) {
      final int left = job.columnCuts[column];
      final int right = job.columnCuts[column + 1];
      final img.Image tile = img.copyCrop(
        source,
        x: left,
        y: top,
        width: math.max(1, right - left),
        height: math.max(1, bottom - top),
      );
      tiles.add(_encodeSplitTile(tile, job.extension));
    }
  }
  return SplitImageResult(tiles: tiles);
}

bool _validSplitCuts(List<int> cuts, int size) {
  if (cuts.length < 2 || cuts.first != 0 || cuts.last != size) return false;
  for (int index = 1; index < cuts.length; index++) {
    if (cuts[index] <= cuts[index - 1]) return false;
  }
  return true;
}

Uint8List _encodeSplitTile(img.Image tile, String extension) {
  switch (extension) {
    case '.jpg':
    case '.jpeg':
      return Uint8List.fromList(img.encodeJpg(tile, quality: 95));
    case '.bmp':
      return Uint8List.fromList(img.encodeBmp(tile));
    case '.gif':
      return Uint8List.fromList(img.encodeGif(tile, singleFrame: true));
    case '.png':
    default:
      return Uint8List.fromList(img.encodePng(tile, singleFrame: true));
  }
}

/// Evenly spaced divider positions that cut [size] pixels into [parts].
List<int> evenSplitDividers(int size, int parts) {
  if (size <= 1 || parts <= 1) return <int>[];
  return List<int>.generate(parts - 1, (int index) => ((index + 1) * size / parts).round());
}
