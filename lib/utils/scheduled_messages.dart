// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
// The SDK does not export its markdown parser but it must be the same as for
// messages which are sent right away.
// ignore: implementation_imports
import 'package:matrix/src/utils/markdown.dart';

class ScheduledMessage {
  final String delayId;
  final DateTime sendAt;
  final String? body;

  const ScheduledMessage({
    required this.delayId,
    required this.sendAt,
    required this.body,
  });
}

extension ScheduledMessagesClientExtension on Client {
  Future<bool> supportsScheduledMessages() async {
    final versions = await getVersions();
    return versions.unstableFeatures?['org.matrix.msc4140'] == true;
  }
}

extension ScheduledMessagesRoomExtension on Room {
  Map<String, Object?> buildTextContent(
    String text, {
    Event? inReplyTo,
    String? threadRootEventId,
    String? threadLastEventId,
  }) {
    final html = markdown(
      text,
      getEmotePacks: () => getImagePacksFlat(ImagePackUsage.emoticon),
      getMention: getMention,
      convertLinebreaks: client.convertLinebreaksInFormatting,
      enableLatex: client.enableLatexMarkdown,
    );
    final mentions = <String>{
      for (final match in RegExp(r'@(\[[^\]]+\]|\S+)').allMatches(text))
        ?_resolveMention(match[0]!),
      ?inReplyTo?.senderId,
    }..remove(client.userID);
    final mentionsRoom = RegExp(r'(^|\s)@room\b').hasMatch(text);
    final replyTarget = inReplyTo?.eventId ?? threadLastEventId;

    return {
      'msgtype': MessageTypes.Text,
      'body': text,
      'format': 'org.matrix.custom.html',
      'formatted_body': html,
      if (mentions.isNotEmpty || mentionsRoom)
        'm.mentions': {
          if (mentionsRoom) 'room': true,
          if (mentions.isNotEmpty) 'user_ids': mentions.toList(),
        },
      if (threadRootEventId != null)
        'm.relates_to': {
          'rel_type': RelationshipTypes.thread,
          'event_id': threadRootEventId,
          'is_falling_back': inReplyTo == null,
          'm.in_reply_to': {'event_id': replyTarget ?? threadRootEventId},
        }
      else if (inReplyTo != null)
        'm.relates_to': {
          'm.in_reply_to': {'event_id': inReplyTo.eventId},
        },
    };
  }

  String? _resolveMention(String mention) =>
      mention.isValidMatrixIdStrict(strictDomainCheck: true)
      ? mention
      : getMention(mention);

  Future<String> scheduleMessage(
    Map<String, Object?> content,
    DateTime sendAt,
  ) async {
    final delay = sendAt.difference(DateTime.now()).inMilliseconds;
    if (delay <= 0) {
      throw ArgumentError.value(sendAt, 'sendAt', 'must be in the future');
    }

    final encryptMessage = encrypted && client.encryptionEnabled;
    if (encrypted && !encryptMessage) {
      throw StateError('Encryption is not available for this chat');
    }
    final payload = encryptMessage
        ? await client.encryption!.encryptGroupMessagePayload(id, content)
        : content;
    final type = encryptMessage ? EventTypes.Encrypted : EventTypes.Message;

    final request = http.Request(
      'PUT',
      client.baseUri!.resolveUri(
        Uri(
          path:
              '_matrix/client/v3/rooms/${Uri.encodeComponent(id)}/send/${Uri.encodeComponent(type)}/${Uri.encodeComponent(client.generateUniqueTransactionId())}',
          queryParameters: {'org.matrix.msc4140.delay': delay.toString()},
        ),
      ),
    );
    request.headers['authorization'] = 'Bearer ${client.bearerToken!}';
    request.headers['content-type'] = 'application/json';
    request.bodyBytes = utf8.encode(jsonEncode(payload));
    final response = await client.httpClient.send(request);
    final body = await response.stream.toBytes();
    if (response.statusCode != 200) client.unexpectedResponse(response, body);

    final json = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    return json['delay_id'] as String;
  }

  Future<List<ScheduledMessage>> loadScheduledMessages() async {
    final messages = <ScheduledMessage>[];
    String? from;
    do {
      final response = await client.getScheduledDelayedEvents(from: from);
      for (final event in response.scheduledEvents) {
        if (event.roomId != id || event.stateKey != null) continue;
        if (event.type != EventTypes.Message &&
            event.type != EventTypes.Encrypted) {
          continue;
        }

        messages.add(
          ScheduledMessage(
            delayId: event.delayId,
            sendAt: DateTime.fromMillisecondsSinceEpoch(
              event.runningSince + event.delay,
            ),
            body: await _readScheduledBody(event),
          ),
        );
      }
      from = response.nextBatch;
    } while (from != null);

    messages.sort((a, b) => a.sendAt.compareTo(b.sendAt));
    return messages;
  }

  Future<String?> _readScheduledBody(ScheduledDelayedEvent event) async {
    if (event.type == EventTypes.Message) {
      return event.content.tryGet<String>('body');
    }

    final sessionId = event.content.tryGet<String>('session_id');
    final ciphertext = event.content.tryGet<String>('ciphertext');
    if (sessionId == null || ciphertext == null) return null;

    try {
      // Decrypting through the SDK would remember the message index for an
      // event ID which doesn't exist yet and then reject the real message as a
      // replay attack.
      final session = await client.encryption?.keyManager
          .loadInboundGroupSession(id, sessionId);
      final plaintext = session?.inboundGroupSession
          ?.decrypt(ciphertext)
          .plaintext;
      if (plaintext == null) return null;

      final payload = jsonDecode(plaintext) as Map<String, Object?>;
      return payload
          .tryGetMap<String, Object?>('content')
          ?.tryGet<String>('body');
    } catch (e, s) {
      Logs().w('Unable to decrypt scheduled message', e, s);
      return null;
    }
  }
}
