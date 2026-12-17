// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat_widgets_dialog.dart';
import 'package:fluffychat/pages/chat/events/html_message.dart';
import 'package:fluffychat/pages/chat/events/live_location_content.dart';
import 'package:fluffychat/pages/chat/threads_dialog.dart';
import 'package:fluffychat/utils/live_location.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';

import 'utils/test_client.dart';

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  late Client client;
  late Room room;

  Future<void> setUpRoom(WidgetTester tester) => tester.runAsync(() async {
    client = await prepareTestClient(loggedIn: true);
    room = Room(id: '!test:example.org', client: client);
  });

  Event createEvent(
    String type,
    Map<String, Object?> content, {
    String id = r'$event',
    String? stateKey,
    String? sender,
  }) => Event(
    type: type,
    content: content,
    eventId: id,
    senderId: sender ?? client.userID!,
    originServerTs: DateTime.now(),
    stateKey: stateKey,
    room: room,
  );

  testWidgets('renders formulas and falls back to the source', (tester) async {
    await setUpRoom(tester);

    Widget message(String html) => _app(
      HtmlMessage(
        html: html,
        room: room,
        fontSize: 16,
        linkStyle: const TextStyle(),
        onOpen: (_) {},
      ),
    );

    await tester.pumpWidget(
      message(
        'Area <span data-mx-maths="\\pi r^2"><code>\\pi r^2</code></span>'
        '<div data-mx-maths="\\frac{a}{b}"><code>x</code></div>',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsNWidgets(2));
    expect(find.textContaining('pi r^2'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      message('<span data-mx-maths="\\frac{a"><code>x</code></span>'),
    );
    await tester.pumpAndSettle();
    expect(find.text(r'\frac{a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows only the start of a live location', (tester) async {
    await setUpRoom(tester);

    Map<String, Object?> info({required bool live}) => {
      'live': live,
      'timeout': 60000,
      LiveLocationEvents.timestampKey: DateTime.now().millisecondsSinceEpoch,
    };
    final start = createEvent(
      LiveLocationEvents.info,
      info(live: true),
      stateKey: client.userID,
    );
    final end = createEvent(
      LiveLocationEvents.info,
      info(live: false),
      id: r'$end',
      stateKey: client.userID,
    );
    final beacon = createEvent(LiveLocationEvents.beacon, {
      LiveLocationEvents.locationKey: {'uri': 'geo:48.2,16.37;u=5'},
    });

    expect([beacon, end, start].filterByVisibleInGui(), [start]);
    expect(start.latestLiveLocation([beacon])?.longitude, 16.37);
    expect(
      start.latestLiveLocation([
        createEvent(
          LiveLocationEvents.beacon,
          beacon.content,
          sender: '@other:example.org',
        ),
      ]),
      isNull,
    );

    await tester.pumpWidget(
      _app(
        LiveLocationContent(
          event: start,
          timeline: Timeline(
            room: room,
            chunk: TimelineChunk(events: []),
          ),
          textColor: Colors.black,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Waiting for the first position...'), findsOneWidget);
    expect(find.text('Stop sharing'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('lists widgets and handles missing threads', (tester) async {
    await setUpRoom(tester);
    room.setState(
      createEvent('im.vector.modular.widgets', {
        'name': 'Notes',
        'type': 'm.custom',
        'url': 'https://notes.example.org/pad',
        'data': {'key': 'value'},
      }, stateKey: 'notes'),
    );

    await tester.pumpWidget(_app(ChatWidgetsDialog(room: room)));
    await tester.pumpAndSettle();
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('notes.example.org'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outlined), findsNothing);

    await tester.pumpWidget(_app(ThreadsDialog(room: room)));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Threads'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
