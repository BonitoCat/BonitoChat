// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/call/screen_share_quality.dart';
import 'package:fluffychat/utils/android_screen_share.dart';
import 'package:fluffychat/utils/call_kit_params.dart';
import 'package:fluffychat/utils/error_reporter.dart';
import 'package:fluffychat/utils/matrix_live_kit_calls/call_keys_event_content.dart';
import 'package:fluffychat/utils/matrix_live_kit_calls/matrix_live_kit_call.dart';
import 'package:fluffychat/utils/matrix_live_kit_calls/matrix_live_kit_call_member.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/position_from_build_context.dart';
import 'package:fluffychat/utils/screen_cast_portal.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:just_audio/just_audio.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class CallViewModelState {
  /// The tile of the stream which is shown in full screen.
  String? fullscreenTrack;
  lk.Room? room;
  lk.LocalVideoTrack? localVideoTrack;
  bool inLobby = false;
  bool startWithAudio = true;
  bool isLoading = false;
  Object? error;
  String? focusedTrack;
}

class CallViewModel extends ValueNotifier<CallViewModelState> {
  final Room room;
  Timeline? timeline;
  final AudioPlayer _audioPlayer = AudioPlayer();
  DateTime? startTime;
  StreamSubscription? _onCallEncryptionKeysSub, _onCallMembersChanged;
  Timer? _resendCallMemberState;
  bool waitForOtherSide = false;
  String? callKitId;

  Set<String> _lastSharedParticipants = {};
  DateTime? _keyCreatedAt;
  Uint8List? _lastKey;

  lk.BaseKeyProvider? _keyProvider;

  /// The call which is currently open.
  static CallViewModel? current;

  CallViewModel({required this.room}) : super(CallViewModelState()) {
    current = this;
    _init();
  }

  void setFullscreenTrack(String? trackId) {
    if (_disposed || value.fullscreenTrack == trackId) return;
    value.fullscreenTrack = trackId;
    notifyListeners();
  }

  void setFocusedTrack(String trackId) {
    Logs().d('Set focus on', trackId);
    if (value.focusedTrack == trackId) {
      value.focusedTrack = null;
    } else {
      value.focusedTrack = trackId;
    }
    notifyListeners();
  }

  Future<void> _onCallEncryptionKeys(CallKeysEvent event) async {
    final callKeys = event.callKeysContent;
    final keyProvider = _keyProvider;
    if (keyProvider == null) {
      ErrorReporter(
        null,
        'Received a new key but the keyProvider is not ready yet!',
      ).onErrorCallback(Exception(), StackTrace.current);
      return;
    }
    final knownCallId = room.ownMatrixRtcMembership?.callId;
    if (callKeys.roomId != room.id ||
        (knownCallId != null && callKeys.session.callId != knownCallId)) {
      Logs().d('Received call key for wrong group call.');
      return;
    }

    await keyProvider.setRawKey(
      base64Decode(callKeys.keys.key),
      participantId: '${event.sender}:${callKeys.member.claimedDeviceId}',
      keyIndex: callKeys.keys.index,
    );
  }

  Future<void> _createKeyAndShare() async {
    final liveKitRoom = value.room;
    if (liveKitRoom == null) return;

    final ownMemberId = '${room.client.userID}:${room.client.deviceID}';

    final currentParticipants =
        room
            .getActiveMatrixRtcMembers()
            .map((member) => member.membershipId)
            .whereType<String>()
            .toSet()
          ..remove(ownMemberId);

    if (setEquals(currentParticipants, _lastSharedParticipants) &&
        currentParticipants.isNotEmpty) {
      Logs().d(
        'Participant list has not changed. No need to share keys again!',
      );
      return;
    }

    var index = liveKitRoom.roomOptions.encryption!.keyProvider.getLatestIndex(
      ownMemberId,
    );

    final keyCreatedAt = _keyCreatedAt;
    final canJustForwardToNewUsers =
        keyCreatedAt != null &&
        DateTime.now().difference(keyCreatedAt).inSeconds < 15 &&
        _lastSharedParticipants.difference(currentParticipants).isEmpty;

    late final Uint8List key;
    if (_lastKey == null || !canJustForwardToNewUsers) {
      // Key generation
      final rng = Random.secure();
      key = Uint8List(16);
      key.setAll(0, Iterable.generate(key.length, (i) => rng.nextInt(256)));
      if (_lastKey != null) index = (index + 1) % 256;

      await liveKitRoom.roomOptions.encryption!.keyProvider.setRawKey(
        key,
        keyIndex: index,
        participantId: ownMemberId,
      );
      _keyCreatedAt = DateTime.now();
      _lastKey = key;
      if (_lastKey != null) {
        await liveKitRoom.e2eeManager?.setKeyIndex(
          index,
          participantIdentity: ownMemberId,
        );
      }
    } else {
      key = _lastKey!;
    }

    final forwardParticipants = canJustForwardToNewUsers
        ? currentParticipants.difference(_lastSharedParticipants)
        : currentParticipants;
    final deviceKeys = <DeviceKeys>[];
    for (final membershipId in forwardParticipants) {
      final membershipParts = membershipId.split(':');
      final deviceId = membershipParts.removeLast();
      final userId = membershipParts.join(':');
      final keys = room.client.userDeviceKeys[userId]?.deviceKeys[deviceId];
      if (keys == null) {
        Logs().w('No device keys found for $membershipId');
        continue;
      }
      deviceKeys.add(keys);
    }

    _lastSharedParticipants = currentParticipants;
    await room.shareMatrixRtcCallKey(
      key: key,
      index: index,
      memberId: ownMemberId,
      deviceKeys: deviceKeys,
    );
  }

  Future<void> _init() async {
    _onCallEncryptionKeysSub = room.client.onCallEncryptionKeys.listen(
      _onCallEncryptionKeys,
    );

    await WakelockPlus.enable();
    await lk.LiveKitClient.initialize();

    // kHKDF matches the key derivation used by element-web's LiveKit JS SDK
    final keyProviderOptions = rtc.KeyProviderOptions(
      sharedKey: false,
      ratchetSalt: Uint8List.fromList('LKFrameEncryptionKey'.codeUnits),
      ratchetWindowSize: 0,
      discardFrameWhenCryptorNotReady: true,
      keyDerivationAlgorithm: rtc.KeyDerivationAlgorithm.kHKDF,
      keyRingSize: 255,
    );
    final nativeKeyProvider = await rtc.frameCryptorFactory
        .createDefaultKeyProvider(keyProviderOptions);
    final baseKeyProvider = _keyProvider = lk.BaseKeyProvider(
      nativeKeyProvider,
      keyProviderOptions,
    );

    final liveKitRoom = value.room = lk.Room(
      roomOptions: lk.RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultAudioCaptureOptions: lk.AudioCaptureOptions(
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true,
          highPassFilter: true,
        ),
        defaultScreenShareCaptureOptions: lk.ScreenShareCaptureOptions(
          useiOSBroadcastExtension: PlatformInfos.isIOS,
        ),
        defaultAudioOutputOptions: lk.AudioOutputOptions(
          speakerOn: PlatformInfos.isMobile,
        ),
        encryption: lk.E2EEOptions(keyProvider: baseKeyProvider),
      ),
    );

    liveKitRoom.events.on<lk.ParticipantConnectedEvent>((event) async {
      if (event.participant.identity ==
          liveKitRoom.localParticipant?.identity) {
        return;
      }
      if (waitForOtherSide) {
        waitForOtherSide = false;
        await _audioPlayer.stop();
        final callKitId = this.callKitId;
        if (callKitId != null) {
          await FlutterCallkitIncoming.setCallConnected(callKitId);
        }
      }
      _playJoinSound();
    });

    liveKitRoom.events.on<lk.ParticipantDisconnectedEvent>(_playLeaveSound);

    liveKitRoom.events.on<lk.TrackE2EEStateEvent>((event) {
      if (event.state == .kOk || event.state == .kNew) {
        Logs().i(
          'E2EE event from ${event.participant} (${event.publication})',
          event.state,
        );
        return;
      }
      if (event.state == .kMissingKey) {
        Logs().d('Waiting for call key...', event);
        return;
      }
      Logs().e('LiveKit E2EE Error', event);
    });

    liveKitRoom.addListener(notifyListeners);

    if (room.isDirectChat && room.hasActiveMatrixRtcCall) {
      await connect();
    } else {
      value.inLobby = true;
      notifyListeners();
    }
  }

  Future<void> togglePreviewCamera() async {
    final lk.LocalVideoTrack? track = value.localVideoTrack;
    if (track != null && !track.muted) {
      track.removeListener(notifyListeners);
      await track.stop();
      await track.dispose();
      value.localVideoTrack = null;
      notifyListeners();
      return;
    }

    if (track != null) {
      track.removeListener(notifyListeners);
      await track.stop();
    }
    value.localVideoTrack = await lk.LocalVideoTrack.createCameraTrack(
      _cameraOptions,
    );
    value.localVideoTrack?.addListener(notifyListeners);

    notifyListeners();
  }

  void togglePreviewMic() {
    value.startWithAudio = !value.startWithAudio;
    notifyListeners();
  }

  bool participantRaisedHand(String matrixId) {
    final timeline = this.timeline;
    if (timeline == null) return false;
    return room.participantRaisedHandInMatrixRtcCall(matrixId, timeline);
  }

  Future<void> _onNewTimelineEvent(int i) async {
    final event = timeline?.events[i];
    if (event == null) return;
    switch (event.type) {
      case 'io.element.call.reaction':
        Logs().d(
          'Call reactions are not yet handled',
          event.content.tryGet<String>('emoji'),
        );
        // TODO: handle reaction
        break;
      case EventTypes.Reaction:
        final reactedEvent = await timeline!.getEventById(
          event.relationshipEventId!,
        );
        if (reactedEvent != null &&
            reactedEvent.type == MatrixRtcCallMember.eventType &&
            event.senderId == reactedEvent.senderId &&
            event.content
                    .tryGetMap<String, Object?>('m.relates_to')
                    ?.tryGet<String>('key') ==
                '🖐️') {
          Logs().d('User raised hand!');
          _playRaiseHandSound();
          notifyListeners();
        }
        break;
      case EventTypes.Redaction:
        notifyListeners();
        break;
    }
  }

  Future<void> connect() async {
    try {
      value.isLoading = true;
      notifyListeners();
      final playWaitingSound =
          !room.hasActiveMatrixRtcCall && room.isDirectChat;

      final intent =
          room.getActiveMatrixRtcMembers().firstOrNull?.callIntent ??
          (value.localVideoTrack?.muted == false ? .video : .voice);
      if (PlatformInfos.isMobile) {
        await lk.AudioManager.instance.setSpeakerOutputPreferred(
          intent == .video,
        );
      }

      timeline = await room.getTimeline(onInsert: _onNewTimelineEvent);
      final credentials = await room.joinMatrixRtcCall(intent: intent);
      _onCallMembersChanged = room.client.onSync.stream
          .where(
            (syncUpdate) => [
              ...?syncUpdate.rooms?.join?[room.id]?.timeline?.events,
              ...?syncUpdate.rooms?.join?[room.id]?.state,
            ].any((event) => event.type == MatrixRtcCallMember.eventType),
          )
          .listen((_) {
            notifyListeners();
            _createKeyAndShare();
          });
      await _createKeyAndShare();

      final bool startWithVideo = value.localVideoTrack?.muted == false;
      final lk.VideoCaptureOptions? previewOptions =
          value.localVideoTrack?.currentOptions;
      final lk.CameraCaptureOptions? cameraOptions =
          previewOptions is lk.CameraCaptureOptions
          ? previewOptions
          : _cameraOptions;
      final startWithAudio = value.startWithAudio;
      await value.localVideoTrack?.stop();
      await value.localVideoTrack?.dispose();
      value.localVideoTrack = null;
      value.inLobby = false;
      await value.room!.connect(
        credentials.url,
        credentials.jwt,
        fastConnectOptions: lk.FastConnectOptions(
          microphone: lk.TrackOption(
            track: startWithAudio
                ? await lk.LocalAudioTrack.create(
                    value.room!.roomOptions.defaultAudioCaptureOptions,
                  )
                : null,
          ),
          camera: lk.TrackOption(
            track: startWithVideo
                ? await lk.LocalVideoTrack.createCameraTrack(cameraOptions)
                : null,
          ),
        ),
      );

      _resendCallMemberState?.cancel();
      _resendCallMemberState = Timer.periodic(const Duration(hours: 1), (_) {
        final ownMembership = room.ownMatrixRtcMembership;
        if (ownMembership == null) {
          _resendCallMemberState?.cancel();
          return;
        }
        room.setMatrixRtcMembershipState(
          ownMembership.fociPreferred,
          intent: intent,
        );
      });
      startTime = DateTime.now();

      if (PlatformInfos.isMobile) {
        final activeCalls = await FlutterCallkitIncoming.activeCalls();
        callKitId = activeCalls
            .firstWhereOrNull(
              (call) =>
                  call.extra?['roomId'] == room.id &&
                  call.extra?['clientName'] == room.client.clientName,
            )
            ?.id;
        if (callKitId == null) {
          final params = await buildFluffyChatCallKitParams(
            room,
            intent: intent,
          );
          await FlutterCallkitIncoming.startCall(params);
          callKitId = params.id;
        }
      }
      if (playWaitingSound) {
        waitForOtherSide = true;
        _playWaitingSound();
      } else {
        final callKitId = this.callKitId;
        if (callKitId != null) {
          await FlutterCallkitIncoming.setCallConnected(callKitId);
        }
        _playJoinSound();
      }

      notifyListeners();
    } catch (e, s) {
      Logs().e('Error while connecting', e, s);
      value.error = e;
      ErrorReporter(null, 'Unable to connect').onErrorCallback(e, s);
    } finally {
      value.isLoading = false;
      notifyListeners();
    }
  }

  static const Duration _leaveTimeout = Duration(seconds: 4);

  Future<void>? _leaving;

  /// Leaves the call without any UI, to be used when the app is being closed.
  Future<void> leave() => _leaving ??= _leave();

  /// Both steps run at once, so that one failing does not prevent the other.
  Future<void> _leave() async {
    final lk.Room? liveKitRoom = value.room;
    if (liveKitRoom == null) return;

    value.room = null;
    liveKitRoom.removeListener(notifyListeners);
    stopWatchingSharedSource();

    Future<void> attempt(String step, Future<void> Function() action) async {
      try {
        await action().timeout(_leaveTimeout);
      } catch (e, s) {
        Logs().w('Unable to $step while closing the app', e, s);
      }
    }

    await Future.wait([
      attempt('disconnect from the call', () async {
        if (liveKitRoom.connectionState != lk.ConnectionState.disconnected) {
          await liveKitRoom.disconnect();
        }
        await liveKitRoom.dispose();
      }),
      if (room.ownMatrixRtcMembership != null)
        attempt('leave the call', room.leaveMatrixRtcCall),
    ]);
  }

  Future<void> close(BuildContext context) async {
    _playLeaveSound();
    final liveKitRoom = value.room;
    if (liveKitRoom != null) {
      liveKitRoom.removeListener(notifyListeners);
      await showFutureLoadingDialog(
        context: context,
        future: () async {
          if (liveKitRoom.connectionState != lk.ConnectionState.disconnected) {
            await liveKitRoom.disconnect();
          }
          await liveKitRoom.dispose();
          value.room = null;
          if (room.ownMatrixRtcMembership != null) {
            await room.leaveMatrixRtcCall();
          }
        },
      );
    }
    if (context.mounted) {
      Matrix.of(context).activeCallRoomId.value = null;
    }
  }

  Timer? _sharedSourceWatchTimer;
  StreamSubscription<rtc.DesktopCapturerSource>? _sharedSourceRemovedSub;

  void watchSharedSource(String sourceId) {
    stopWatchingSharedSource();

    // The only source is a placeholder then, and requesting the windows would
    // crash the app.
    if (ScreenCastPortal.isUsed) {
      _portalClosedSub = ScreenCastPortal.onClosed.listen((String session) {
        if (session == _portalSession) _endScreenShareBecauseSourceVanished();
      });
      return;
    }

    _sharedSourceRemovedSub = rtc.desktopCapturer.onRemoved.stream.listen((
      rtc.DesktopCapturerSource source,
    ) {
      if (source.id != sourceId) return;

      _endScreenShareBecauseSourceVanished();
    });
    _sharedSourceWatchTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => rtc.desktopCapturer
          .updateSources(types: [rtc.SourceType.Screen, rtc.SourceType.Window])
          .catchError((Object _) => false),
    );
  }

  StreamSubscription<String>? _portalClosedSub;
  String? _portalSession;

  /// Whether the dialog of the desktop for choosing a source is open.
  bool isSelectingScreenShare = false;

  bool _disposed = false;

  StreamSubscription<void>? _androidEndedSub;

  /// Shares the screen on Android, where it is chosen in a system dialog. The
  /// quality is the default one.
  Future<void> startAndroidScreenShare() async {
    final ScreenShareQuality quality = ScreenShareQuality.load();

    isSelectingScreenShare = true;
    notifyListeners();
    lk.LocalVideoTrack? track;
    bool published = false;
    try {
      if (!await AndroidScreenShare.start() || _disposed) return;

      track = await lk.LocalVideoTrack.createScreenShareTrack(
        quality.captureOptions(),
      );
      final lk.LocalParticipant? participant = value.room?.localParticipant;
      if (participant == null || _disposed) return;

      _androidEndedSub?.cancel();
      _androidEndedSub = AndroidScreenShare.onEnded.listen(
        (_) => _endScreenShareBecauseSourceVanished(),
      );
      await participant.publishVideoTrack(
        track,
        publishOptions: quality.publishOptions,
      );
      published = true;
      if (_androidEndedSub == null) {
        // Ended by the user while publishing.
        await participant.setScreenShareEnabled(false);
        return;
      }
      await scaleScreenShare(track, quality);
    } finally {
      isSelectingScreenShare = false;
      if (!published) {
        await track?.stop();
        await AndroidScreenShare.stop();
      }
      if (!_disposed) notifyListeners();
    }
  }

  /// Creates the track for sharing the screen. On Wayland this waits until the
  /// user has chosen a source and returns null if they cancel.
  Future<lk.LocalVideoTrack?> createScreenShareTrack(
    lk.ScreenShareCaptureOptions options,
  ) async {
    if (!ScreenCastPortal.isUsed) {
      return lk.LocalVideoTrack.createScreenShareTrack(options);
    }

    isSelectingScreenShare = true;
    notifyListeners();
    try {
      final Future<String?> selection = ScreenCastPortal.waitForSelection();
      final lk.LocalVideoTrack track =
          await lk.LocalVideoTrack.createScreenShareTrack(options);
      final String? session = await selection;
      if (session == null || _disposed) {
        await track.stop();
        return null;
      }

      _portalSession = session;
      return track;
    } finally {
      isSelectingScreenShare = false;
      if (!_disposed) notifyListeners();
    }
  }

  void stopWatchingSharedSource() {
    _portalClosedSub?.cancel();
    _portalClosedSub = null;
    if (AndroidScreenShare.isUsed) {
      _androidEndedSub?.cancel();
      _androidEndedSub = null;
      AndroidScreenShare.stop();
    }
    _sharedSourceWatchTimer?.cancel();
    _sharedSourceWatchTimer = null;
    _sharedSourceRemovedSub?.cancel();
    _sharedSourceRemovedSub = null;
    _screenShareScaler?.dispose();
    _screenShareScaler = null;
  }

  ScreenShareScaler? _screenShareScaler;

  Future<void> scaleScreenShare(
    lk.LocalVideoTrack track,
    ScreenShareQuality quality,
  ) async {
    final lk.Room? room = value.room;
    if (room == null) return;

    await _screenShareScaler?.dispose();
    final ScreenShareScaler scaler = ScreenShareScaler(track, quality);
    _screenShareScaler = scaler;
    await scaler.start(room);
  }

  Future<void> _endScreenShareBecauseSourceVanished() async {
    stopWatchingSharedSource();

    final lk.LocalParticipant? participant = value.room?.localParticipant;
    if (participant == null) return;
    if (!participant.isScreenShareEnabled()) return;

    await participant.setScreenShareEnabled(false);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (current == this) current = null;
    stopWatchingSharedSource();
    _onCallEncryptionKeysSub?.cancel();
    _onCallMembersChanged?.cancel();
    _resendCallMemberState?.cancel();
    timeline?.cancelSubscriptions();
    value.localVideoTrack?.dispose();
    final callKitId = this.callKitId;
    if (callKitId != null) {
      FlutterCallkitIncoming.endCall(callKitId);
    }
    final liveKitRoom = value.room;
    if (liveKitRoom != null) {
      liveKitRoom.removeListener(notifyListeners);
      if (liveKitRoom.connectionState != lk.ConnectionState.disconnected) {
        liveKitRoom.disconnect();
      }
      liveKitRoom.dispose();
      room.leaveMatrixRtcCall();
    }
    _audioPlayer.dispose();
    WakelockPlus.disable();
    super.dispose();
  }

  Future<void> _playSoundIndex(
    AudioSource audioSource, {
    LoopMode loopMode = .off,
  }) async {
    if (_audioPlayer.playing) await _audioPlayer.stop();
    await _audioPlayer.setAudioSource(audioSource);
    if (_audioPlayer.loopMode != loopMode) {
      await _audioPlayer.setLoopMode(loopMode);
    }
    try {
      await _audioPlayer.play();
    } catch (e) {
      Logs().w('Unable to start audio player. Try again...', e);
      await Future.delayed(const Duration(milliseconds: 300));
      await _audioPlayer.play();
    }
  }

  final _joinSource = AudioSource.asset('assets/sounds/call_join.mp3');
  final _leaveSource = AudioSource.asset('assets/sounds/call_leave.mp3');
  final _raiseHandSource = AudioSource.asset(
    'assets/sounds/call_attention.mp3',
  );
  final _waitSource = AudioSource.asset('assets/sounds/call_wait.mp3');

  Future<void> _playJoinSound() => _playSoundIndex(_joinSource);

  Future<void> _playLeaveSound([_]) => _playSoundIndex(_leaveSource);

  Future<void> _playRaiseHandSound() => _playSoundIndex(_raiseHandSource);

  Future<void> _playWaitingSound() =>
      _playSoundIndex(_waitSource, loopMode: .all);

  Future<lk.MediaDevice?> _selectMediaDevice(
    BuildContext context,
    List<lk.MediaDevice> devices,
    String? activeDeviceId,
  ) async {
    if (!context.mounted) return null;
    return await showMenu<lk.MediaDevice>(
      context: context,
      position: context.position,
      items: _deviceMenuItems(context, devices, activeDeviceId),
    );
  }

  List<PopupMenuItem<lk.MediaDevice>> _deviceMenuItems(
    BuildContext context,
    List<lk.MediaDevice> devices,
    String? activeDeviceId,
  ) => devices.isEmpty
      ? [
          PopupMenuItem(
            enabled: false,
            child: Text(L10n.of(context).noDevicesFound),
          ),
        ]
      : devices
            .map(
              (device) => PopupMenuItem(
                value: device,
                child: Row(
                  mainAxisSize: .min,
                  spacing: 12,
                  children: [
                    Icon(
                      device.deviceId == activeDeviceId
                          ? Icons.check_circle_outlined
                          : Icons.circle_outlined,
                    ),
                    Expanded(
                      child: Text(
                        device.label,
                        maxLines: 1,
                        overflow: .ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            )
            .toList();

  Future<void> selectCamera(BuildContext context) async {
    final devices = await lk.Hardware.instance.videoInputs();
    if (!context.mounted) return;
    final source = await _selectMediaDevice(
      context,
      devices,
      value.room?.selectedVideoInputDeviceId,
    );
    if (source == null) return;
    await _useCamera(source);
  }

  lk.CameraCaptureOptions? get _cameraOptions =>
      value.room?.roomOptions.defaultCameraCaptureOptions;

  /// The track of the own camera, if it is turned on.
  lk.LocalVideoTrack? get _cameraTrack {
    if (value.inLobby) return value.localVideoTrack;
    final lk.Track? track = value.room?.localParticipant
        ?.getTrackPublicationBySource(lk.TrackSource.camera)
        ?.track;
    return track is lk.LocalVideoTrack ? track : null;
  }

  bool get isCameraOn => _cameraTrack?.muted == false;

  Future<void> _useCamera(lk.MediaDevice device) async {
    final lk.Room? liveKitRoom = value.room;
    if (liveKitRoom == null) return;

    // LiveKit would start a camera which is turned off when switching it. The
    // track is created again with the new camera once it is turned on.
    final lk.LocalTrackPublication? publication = liveKitRoom.localParticipant
        ?.getTrackPublicationBySource(lk.TrackSource.camera);
    if (publication != null && publication.muted) {
      await liveKitRoom.localParticipant?.removePublishedTrack(publication.sid);
    }
    await liveKitRoom.setVideoInputDevice(device);

    final lk.LocalVideoTrack? track = _cameraTrack;
    if (track == null || track.muted) return;
    if (value.inLobby) {
      await _restartPreview(_cameraOptions);
      return;
    }

    // LiveKit only switches the first video, which can be the shared screen.
    if (track.currentOptions.deviceId != device.deviceId) {
      await track.switchCamera(device.deviceId);
    }
    notifyListeners();
  }

  /// Switches between the front and the back camera.
  Future<void> flipCamera() async {
    final lk.LocalVideoTrack? track = _cameraTrack;
    final lk.VideoCaptureOptions? options = track?.currentOptions;
    if (track == null || options is! lk.CameraCaptureOptions) return;

    final lk.CameraPosition position = options.cameraPosition.switched();
    if (value.inLobby) {
      await _restartPreview(lk.CameraCaptureOptions(cameraPosition: position));
      return;
    }

    await track.setCameraPosition(position);
    notifyListeners();
  }

  /// The preview is not published, so LiveKit cannot switch its camera.
  Future<void> _restartPreview(lk.CameraCaptureOptions? options) async {
    final lk.LocalVideoTrack? oldTrack = value.localVideoTrack;
    value.localVideoTrack = null;
    notifyListeners();
    oldTrack?.removeListener(notifyListeners);
    await oldTrack?.stop();
    await oldTrack?.dispose();

    value.localVideoTrack = await lk.LocalVideoTrack.createCameraTrack(options);
    value.localVideoTrack?.addListener(notifyListeners);
    notifyListeners();
  }

  /// Opens a menu with all microphones and speakers.
  Future<void> selectAudioDevices(BuildContext context) async {
    final List<lk.MediaDevice> microphones = await lk.Hardware.instance
        .audioInputs();
    final List<lk.MediaDevice> speakers = await lk.Hardware.instance
        .audioOutputs();
    if (!context.mounted) return;

    final L10n l10n = L10n.of(context);
    final bool preferSpeaker =
        lk.AudioManager.instance.isSpeakerOutputPreferred;
    PopupMenuItem<lk.MediaDevice> header(IconData icon, String title) =>
        PopupMenuItem(
          enabled: false,
          child: Row(
            mainAxisSize: .min,
            spacing: 12,
            children: [Icon(icon), Text(title)],
          ),
        );

    final lk.MediaDevice? device = await showMenu<lk.MediaDevice>(
      context: context,
      position: context.position,
      items: [
        header(Icons.mic_outlined, l10n.selectMicrophone),
        ..._deviceMenuItems(
          context,
          microphones,
          value.room?.selectedAudioInputDeviceId,
        ),
        const PopupMenuDivider(),
        header(Icons.volume_up_outlined, l10n.selectSpeaker),
        if (speakers.isEmpty && PlatformInfos.isMobile)
          PopupMenuItem(
            onTap: () => lk.AudioManager.instance.setSpeakerOutputPreferred(
              !preferSpeaker,
            ),
            child: Row(
              mainAxisSize: .min,
              spacing: 12,
              children: [
                Icon(
                  preferSpeaker
                      ? Icons.check_circle_outlined
                      : Icons.circle_outlined,
                ),
                Expanded(
                  child: Text(
                    l10n.preferSpeaker,
                    maxLines: 1,
                    overflow: .ellipsis,
                  ),
                ),
              ],
            ),
          )
        else
          ..._deviceMenuItems(
            context,
            speakers,
            value.room?.selectedAudioOutputDeviceId,
          ),
      ],
    );
    if (device == null) return;

    if (device.kind == 'audiooutput') {
      await value.room?.setAudioOutputDevice(device);
    } else {
      await value.room?.setAudioInputDevice(device);
    }
  }
}
