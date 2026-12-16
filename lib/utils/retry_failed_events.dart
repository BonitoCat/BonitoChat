import 'package:matrix/matrix.dart';

abstract class FailedEventsRetrier {
  static final Set<String> _attempted = <String>{};

  static Future<void> retryEvents(Iterable<Event> events) async {
    final List<Event> failedEvents = events
        .where((Event event) => event.status.isError)
        .where((Event event) => event.redacts == null)
        .toList()
        .reversed
        .toList();

    for (final Event event in failedEvents) {
      final String key = event.transactionId ?? event.eventId;
      if (!_attempted.add(key)) continue;

      try {
        await event.sendAgain();
      } catch (e, s) {
        Logs().w('Unable to resend failed event $key', e, s);
      }
    }
  }

  static Future<void> retryRoom(Room room) async {
    final Event? lastEvent = room.lastEvent;
    if (lastEvent == null) return;
    if (!lastEvent.status.isError) return;

    Timeline? timeline;
    try {
      timeline = await room.getTimeline();
      await retryEvents(timeline.events);
    } catch (e, s) {
      Logs().w('Unable to resend failed events in ${room.id}', e, s);
    } finally {
      timeline?.cancelSubscriptions();
    }
  }

  static Future<void> retryClient(Client client) async {
    for (final Room room in client.rooms.toList()) {
      await retryRoom(room);
    }
  }

  static Future<void> retryAgain(Event event) async {
    _attempted.remove(event.transactionId ?? event.eventId);
    await event.sendAgain();
  }
}
