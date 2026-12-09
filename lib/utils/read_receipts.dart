import 'package:matrix/matrix.dart';

class ReadReceiptInfo {
  final Map<String, List<User>> readersByEventId;
  final String? sentMarkerEventId;

  const ReadReceiptInfo({
    required this.readersByEventId,
    required this.sentMarkerEventId,
  });

  List<User> readersOf(Event event) =>
      readersByEventId[event.eventId] ?? const <User>[];
}

ReadReceiptInfo computeReadReceipts(
  Room room,
  List<Event> allEvents,
  List<Event> visibleEvents,
) {
  final String? ownUserId = room.client.userID;
  final LatestReceiptState state = room.receiptState;

  final Map<String, LatestReceiptStateData> latestByUser =
      <String, LatestReceiptStateData>{};
  final List<Map<String, LatestReceiptStateData>> sources =
      <Map<String, LatestReceiptStateData>>[
        state.global.otherUsers,
        if (state.mainThread != null) state.mainThread!.otherUsers,
      ];
  for (final Map<String, LatestReceiptStateData> source in sources) {
    for (final MapEntry<String, LatestReceiptStateData> entry
        in source.entries) {
      if (entry.key == ownUserId) continue;

      final LatestReceiptStateData? existing = latestByUser[entry.key];
      if (existing != null && existing.ts >= entry.value.ts) continue;

      latestByUser[entry.key] = entry.value;
    }
  }

  final Map<String, int> indexById = <String, int>{
    for (int i = 0; i < allEvents.length; i++) allEvents[i].eventId: i,
  };
  final Set<String> visibleIds = visibleEvents
      .map((Event event) => event.eventId)
      .toSet();

  final Map<String, List<MapEntry<User, int>>> collected =
      <String, List<MapEntry<User, int>>>{};
  for (final MapEntry<String, LatestReceiptStateData> entry
      in latestByUser.entries) {
    final int? start = indexById[entry.value.eventId];
    if (start == null) continue;

    for (int i = start; i < allEvents.length; i++) {
      final String eventId = allEvents[i].eventId;
      if (!visibleIds.contains(eventId)) continue;

      collected
          .putIfAbsent(eventId, () => <MapEntry<User, int>>[])
          .add(
            MapEntry<User, int>(
              room.unsafeGetUserFromMemoryOrFallback(entry.key),
              entry.value.ts,
            ),
          );
      break;
    }
  }

  final Map<String, List<User>> readers = <String, List<User>>{
    for (final MapEntry<String, List<MapEntry<User, int>>> entry
        in collected.entries)
      entry.key:
          (entry.value..sort(
                (MapEntry<User, int> a, MapEntry<User, int> b) =>
                    b.value.compareTo(a.value),
              ))
              .map((MapEntry<User, int> pair) => pair.key)
              .toList(),
  };

  String? sentMarkerEventId;
  for (final Event event in visibleEvents) {
    if (readers.containsKey(event.eventId)) break;
    if (event.senderId != ownUserId) continue;
    if (!event.status.isSent) continue;

    sentMarkerEventId = event.eventId;
    break;
  }

  return ReadReceiptInfo(
    readersByEventId: readers,
    sentMarkerEventId: sentMarkerEventId,
  );
}
