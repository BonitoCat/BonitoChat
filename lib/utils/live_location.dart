// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:matrix/matrix.dart';

/// Live location sharing as described in
/// https://github.com/matrix-org/matrix-spec-proposals/pull/3489 with the
/// unstable identifiers which other clients use.
abstract class LiveLocationEvents {
  static const String info = 'org.matrix.msc3672.beacon_info';
  static const String beacon = 'org.matrix.msc3672.beacon';
  static const String timestampKey = 'org.matrix.msc3488.ts';
  static const String locationKey = 'org.matrix.msc3488.location';
  static const String assetKey = 'org.matrix.msc3488.asset';
}

class LiveLocationPosition {
  final double latitude;
  final double longitude;
  final DateTime timestamp;

  const LiveLocationPosition({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
  });

  static LiveLocationPosition? fromEvent(Event event) {
    if (event.type != LiveLocationEvents.beacon || event.redacted) return null;

    final uri = Uri.tryParse(
      event.content
              .tryGetMap<String, Object?>(LiveLocationEvents.locationKey)
              ?.tryGet<String>('uri') ??
          '',
    );
    if (uri == null || uri.scheme != 'geo') return null;

    final coordinates = uri.path.split(';').first.split(',');
    if (coordinates.length < 2) return null;

    final latitude = double.tryParse(coordinates[0]);
    final longitude = double.tryParse(coordinates[1]);
    if (latitude == null || longitude == null) return null;
    if (latitude.abs() > 90 || longitude.abs() > 180) return null;

    final timestamp = event.content.tryGet<int>(
      LiveLocationEvents.timestampKey,
    );
    return LiveLocationPosition(
      latitude: latitude,
      longitude: longitude,
      timestamp: timestamp == null
          ? event.originServerTs
          : DateTime.fromMillisecondsSinceEpoch(timestamp),
    );
  }

  String get geoUri => 'geo:$latitude,$longitude';
}

extension LiveLocationEventExtension on Event {
  bool get isLiveLocationStart =>
      type == LiveLocationEvents.info && content['live'] == true && !redacted;

  DateTime get liveLocationEnd {
    final start = content.tryGet<int>(LiveLocationEvents.timestampKey);
    return (start == null
            ? originServerTs
            : DateTime.fromMillisecondsSinceEpoch(start))
        .add(Duration(milliseconds: content.tryGet<int>('timeout') ?? 0));
  }

  bool get isLiveLocationActive {
    if (!isLiveLocationStart) return false;
    if (!liveLocationEnd.isAfter(DateTime.now())) return false;

    final current = room.getState(LiveLocationEvents.info, senderId);
    if (current is! Event) return current == null;

    return current.eventId == eventId;
  }

  LiveLocationPosition? latestLiveLocation(Iterable<Event> beacons) {
    LiveLocationPosition? latest;
    for (final beacon in beacons) {
      if (beacon.senderId != senderId) continue;

      final position = LiveLocationPosition.fromEvent(beacon);
      if (position == null) continue;
      if (latest != null && !position.timestamp.isAfter(latest.timestamp)) {
        continue;
      }
      latest = position;
    }
    return latest;
  }
}

extension LiveLocationRoomExtension on Room {
  bool get canShareLiveLocation =>
      canChangeStateEvent(LiveLocationEvents.info) &&
      canSendEvent(
        encrypted ? EventTypes.Encrypted : LiveLocationEvents.beacon,
      );

  Map<String, Object?> _infoContent({
    required bool live,
    required DateTime start,
    required Duration duration,
  }) => {
    'live': live,
    'timeout': duration.inMilliseconds,
    LiveLocationEvents.timestampKey: start.millisecondsSinceEpoch,
    LiveLocationEvents.assetKey: {'type': 'm.self'},
  };

  Future<String> sendLiveLocationInfo({
    required bool live,
    required DateTime start,
    required Duration duration,
  }) => client.setRoomStateWithKey(
    id,
    LiveLocationEvents.info,
    client.userID!,
    _infoContent(live: live, start: start, duration: duration),
  );

  Future<void> sendLiveLocationBeacon(
    String infoEventId,
    LiveLocationPosition position,
  ) => sendEvent({
    'm.relates_to': {
      'rel_type': RelationshipTypes.reference,
      'event_id': infoEventId,
    },
    LiveLocationEvents.locationKey: {'uri': position.geoUri},
    LiveLocationEvents.timestampKey: position.timestamp.millisecondsSinceEpoch,
  }, type: LiveLocationEvents.beacon);
}

class _LiveLocationShare {
  final Room room;
  final String infoEventId;
  final DateTime start;
  final Duration duration;
  StreamSubscription<LiveLocationPosition>? subscription;
  Timer? endTimer;
  DateTime? lastSent;

  _LiveLocationShare({
    required this.room,
    required this.infoEventId,
    required this.start,
    required this.duration,
  });

  void cancel() {
    subscription?.cancel();
    endTimer?.cancel();
  }
}

/// Keeps sending the own position while the app is running.
abstract class LiveLocationSharer {
  static const Duration _minInterval = Duration(seconds: 10);
  static final Map<String, _LiveLocationShare> _shares = {};

  static String _key(Room room) => '${room.client.clientName}|${room.id}';

  @visibleForTesting
  static Stream<LiveLocationPosition> Function() positions = _devicePositions;

  static Stream<LiveLocationPosition> _devicePositions() =>
      Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).map(
        (position) => LiveLocationPosition(
          latitude: position.latitude,
          longitude: position.longitude,
          timestamp: position.timestamp,
        ),
      );

  static bool isSharing(Room room) => _shares.containsKey(_key(room));

  static Future<void> start(
    Room room,
    Duration duration, {
    LiveLocationPosition? initialPosition,
  }) async {
    await stop(room);

    final startedAt = DateTime.now();
    final infoEventId = await room.sendLiveLocationInfo(
      live: true,
      start: startedAt,
      duration: duration,
    );
    final share = _LiveLocationShare(
      room: room,
      infoEventId: infoEventId,
      start: startedAt,
      duration: duration,
    );
    _shares[_key(room)] = share;
    share.endTimer = Timer(duration, () => _stopInBackground(room));
    if (initialPosition != null) await _send(share, initialPosition);
    share.subscription = positions().listen(
      (position) => _send(share, position),
      onError: (Object e, StackTrace s) {
        Logs().w('Live location is no longer available', e, s);
        _stopInBackground(room);
      },
    );
  }

  static Future<void> _send(
    _LiveLocationShare share,
    LiveLocationPosition position,
  ) async {
    final now = DateTime.now();
    final lastSent = share.lastSent;
    if (lastSent != null && now.difference(lastSent) < _minInterval) return;

    share.lastSent = now;
    try {
      await share.room.sendLiveLocationBeacon(share.infoEventId, position);
    } catch (e, s) {
      Logs().w('Unable to send live location', e, s);
    }
  }

  static Future<void> _stopInBackground(Room room) async {
    try {
      await stop(room);
    } catch (e, s) {
      Logs().w('Unable to announce the end of the live location', e, s);
    }
  }

  /// Also ends shares which were started before the app was restarted.
  static Future<void> stop(Room room) async {
    final share = _shares.remove(_key(room));
    share?.cancel();

    final state = room.getState(LiveLocationEvents.info, room.client.userID!);
    if (share == null && state?.content['live'] != true) return;

    await room.sendLiveLocationInfo(
      live: false,
      start:
          share?.start ??
          DateTime.fromMillisecondsSinceEpoch(
            state?.content.tryGet<int>(LiveLocationEvents.timestampKey) ?? 0,
          ),
      duration:
          share?.duration ??
          Duration(milliseconds: state?.content.tryGet<int>('timeout') ?? 0),
    );
  }
}
