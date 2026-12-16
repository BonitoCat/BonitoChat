import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:matrix/matrix.dart';

/// The resolution and frame rate in which the screen is sent.
class ScreenShareQuality {
  /// Sends the source in its own resolution.
  static const int originalHeight = 0;

  static const int defaultHeight = 1080;
  static const int defaultFrameRate = 30;

  static const List<int> heights = [480, 720, 1080, 1440, 2160, originalHeight];

  /// The native screen capturer does not support more than 60 fps.
  static const List<int> frameRates = [5, 10, 15, 20, 24, 30, 45, 60];

  final int height;
  final int frameRate;

  const ScreenShareQuality({
    this.height = defaultHeight,
    this.frameRate = defaultFrameRate,
  });

  /// The quality used last.
  factory ScreenShareQuality.load() {
    final height = AppSettings.screenShareHeight.value;
    final frameRate = AppSettings.screenShareFrameRate.value;

    return ScreenShareQuality(
      height: heights.contains(height) ? height : defaultHeight,
      frameRate: frameRates.contains(frameRate) ? frameRate : defaultFrameRate,
    );
  }

  Future<void> save() async {
    await AppSettings.screenShareHeight.setItem(height);
    await AppSettings.screenShareFrameRate.setItem(frameRate);
  }

  ScreenShareQuality copyWith({int? height, int? frameRate}) =>
      ScreenShareQuality(
        height: height ?? this.height,
        frameRate: frameRate ?? this.frameRate,
      );

  lk.VideoDimensions get dimensions => switch (height) {
    480 => const lk.VideoDimensions(854, 480),
    720 => lk.VideoDimensionsPresets.h720_169,
    1080 => lk.VideoDimensionsPresets.h1080_169,
    1440 => lk.VideoDimensionsPresets.h1440_169,
    _ => lk.VideoDimensionsPresets.h2160_169,
  };

  int get maxBitrate {
    final kbpsAt30Fps = switch (height) {
      480 => 1500,
      720 => 3000,
      1080 => 6000,
      1440 => 10000,
      2160 => 18000,
      // Most screens are between 1080p and 1440p.
      _ => 10000,
    };
    // Twice the frames need about 1.5 times the bitrate.
    final factor = pow(frameRate / 30, 0.585);

    return (kbpsAt30Fps * factor).round() * 1000;
  }

  lk.VideoEncoding get encoding =>
      lk.VideoEncoding(maxBitrate: maxBitrate, maxFramerate: frameRate);

  lk.ScreenShareCaptureOptions captureOptions({String? sourceId}) =>
      lk.ScreenShareCaptureOptions(
        sourceId: sourceId,
        maxFrameRate: frameRate.toDouble(),
        params: lk.VideoParameters(dimensions: dimensions, encoding: encoding),
      );

  lk.VideoPublishOptions get publishOptions => lk.VideoPublishOptions(
    simulcast: false,
    screenShareEncoding: encoding,
    degradationPreference: frameRate >= 24
        ? lk.DegradationPreference.maintainFramerate
        : lk.DegradationPreference.maintainResolution,
  );

  /// By how much a source must be scaled down to get the wanted [height]. The
  /// aspect ratio is kept and sources are never scaled up.
  double scaleDownFor(Size source) {
    if (height == originalHeight || source.isEmpty) return 1;

    return max(1, source.shortestSide / height);
  }
}

/// Scales a published screen share down to the wanted resolution.
///
/// The desktop capturers ignore the requested resolution and always deliver
/// the one of the source. It is only known once there are frames, and it
/// changes when a shared window is resized, so this watches the frames.
class ScreenShareScaler {
  final lk.LocalVideoTrack track;
  final ScreenShareQuality quality;

  final rtc.RTCVideoRenderer _renderer = rtc.RTCVideoRenderer();
  lk.CancelListenFunc? _cancelRepublishListener;
  bool _disposed = false;

  ScreenShareScaler(this.track, this.quality);

  Future<void> start(lk.Room room) async {
    if (quality.height == ScreenShareQuality.originalHeight) return;

    // LiveKit publishes the track with a new sender after a reconnect.
    _cancelRepublishListener = room.events.on<lk.LocalTrackPublishedEvent>((
      event,
    ) {
      if (event.publication.track == track) _apply();
    });

    try {
      await _renderer.initialize();
      if (_disposed) {
        await _renderer.dispose();
        return;
      }
      _renderer.onResize = _apply;
      await _renderer.setSrcObject(stream: track.mediaStream);
    } catch (e, s) {
      Logs().w('Unable to watch the size of the screen share', e, s);
    }
  }

  Future<void> _apply() async {
    if (_disposed) return;

    final sender = track.sender;
    final source = Size(
      _renderer.videoWidth.toDouble(),
      _renderer.videoHeight.toDouble(),
    );
    if (sender == null || source.isEmpty) return;

    final parameters = sender.parameters;
    final encoding = parameters.encodings?.firstOrNull;
    if (encoding == null) return;

    final scale = quality.scaleDownFor(source);
    if (encoding.scaleResolutionDownBy == scale) return;

    encoding.scaleResolutionDownBy = scale;
    try {
      final success = await sender.setParameters(parameters);
      if (!success) Logs().w('Screen share could not be scaled by $scale');
    } catch (e, s) {
      Logs().w('Unable to scale the screen share', e, s);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _renderer.onResize = null;
    await _cancelRepublishListener?.call();
    if (_renderer.textureId == null) return;
    try {
      await _renderer.dispose();
    } catch (e, s) {
      Logs().w('Unable to dispose the screen share renderer', e, s);
    }
  }
}
