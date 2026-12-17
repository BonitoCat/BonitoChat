// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

class ThreadSummary {
  final Event root;
  final Event? latestEvent;
  final int replyCount;

  const ThreadSummary({
    required this.root,
    required this.latestEvent,
    required this.replyCount,
  });

  DateTime get lastActivity =>
      latestEvent?.originServerTs ?? root.originServerTs;

  bool get isUnread {
    final latestEvent = this.latestEvent;
    if (latestEvent == null) return false;

    final room = root.room;
    if (latestEvent.senderId == room.client.userID) return false;

    final receipts = room.receiptState;
    final receipt =
        receipts.byThread[root.eventId]?.latestOwnReceipt ??
        receipts.global.latestOwnReceipt;
    if (receipt == null) return true;
    if (receipt.eventId == latestEvent.eventId) return false;

    return latestEvent.originServerTs.isAfter(receipt.timestamp);
  }
}

class ThreadPage {
  final List<ThreadSummary> threads;
  final String? nextBatch;

  const ThreadPage({required this.threads, required this.nextBatch});
}

extension RelatedEventsExtension on Room {
  Future<Event> decryptMatrixEvent(MatrixEvent matrixEvent) async {
    final event = Event.fromMatrixEvent(matrixEvent, this);
    final encryption = client.encryption;
    if (event.type != EventTypes.Encrypted || encryption == null) return event;

    return encryption.decryptRoomEvent(event);
  }

  /// All versions of an edited message, newest first. The last entry is the
  /// original message.
  Future<List<Event>> loadEditHistory(Event original) async {
    final edits = <Event>[];
    String? from;
    do {
      final response = await client.getRelatingEventsWithRelType(
        id,
        original.eventId,
        RelationshipTypes.edit,
        from: from,
        limit: 50,
      );
      edits.addAll(await Future.wait(response.chunk.map(decryptMatrixEvent)));
      from = response.nextBatch;
    } while (from != null);

    final versions = edits
        .where((edit) => edit.senderId == original.senderId && !edit.redacted)
        .map(_withNewContent)
        .nonNulls
        .toList();
    versions.sort((a, b) => b.originServerTs.compareTo(a.originServerTs));

    return [...versions, original];
  }

  Event? _withNewContent(Event edit) {
    final newContent = edit.content.tryGetMap<String, Object?>('m.new_content');
    if (newContent == null) return null;

    final json = edit.toJson();
    json['content'] = newContent;
    return Event.fromJson(json, this);
  }

  Future<ThreadPage> loadThreads({String? from}) async {
    final response = await client.getThreadRoots(
      id,
      include: Include.all,
      limit: 30,
      from: from,
    );
    final threads = await Future.wait(response.chunk.map(_toThreadSummary));

    return ThreadPage(threads: threads, nextBatch: response.nextBatch);
  }

  Future<ThreadSummary> _toThreadSummary(MatrixEvent matrixEvent) async {
    final bundle = matrixEvent.unsigned
        ?.tryGetMap<String, Object?>('m.relations')
        ?.tryGetMap<String, Object?>(RelationshipTypes.thread);
    final latestJson = bundle?.tryGetMap<String, Object?>('latest_event');

    return ThreadSummary(
      root: await decryptMatrixEvent(matrixEvent),
      latestEvent: latestJson == null
          ? null
          : await decryptMatrixEvent(
              MatrixEvent.fromJson({'room_id': id, ...latestJson}),
            ),
      replyCount: bundle?.tryGet<int>('count') ?? 0,
    );
  }

  /// The event closest to [date], preferring the first one after it.
  Future<String?> findEventIdByDate(DateTime date) async {
    for (final direction in [Direction.f, Direction.b]) {
      try {
        final response = await client.getEventByTimestamp(
          id,
          date.millisecondsSinceEpoch,
          direction,
        );
        return response.eventId;
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      }
    }
    return null;
  }
}
