// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/desktop_tray.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/incoming_call_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:universal_html/html.dart' as html;

extension LocalNotificationsExtension on MatrixState {
  static final html.AudioElement _audioPlayer = html.AudioElement()
    ..src = 'assets/assets/sounds/notification.mp3'
    ..load();

  Future<void> showLocalNotification(Event event) async {
    if (event.type == RtcNotificationContent.eventType &&
        event.tryParseRtcNotificationContent()?.notificationType == .ring) {
      final context =
          FluffyChatApp.router.routerDelegate.navigatorKey.currentContext ??
          this.context;
      showDialog<bool>(
        context: context,
        builder: (_) => IncomingCallDialog(event: event),
      ).then((joinCall) {
        if (joinCall != true) return;
        if (!context.mounted) return;
        setActiveClient(event.room.client);
        FluffyChatApp.router.go('/rooms/${event.room.id}?action=call');
      });
    }

    if (kIsWeb &&
        WebFlutterLocalNotificationsPlugin().permissionStatus != .granted) {
      return;
    }

    if (DesktopTray.doNotDisturb) return;

    final l10n = L10n.of(context);
    final roomId = event.room.id;
    if (activeRoomId == roomId && DesktopTray.isWindowVisible) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        return;
      }
    }

    final User sender =
        await event.fetchSenderUser() ?? event.senderFromMemoryOrFallback;
    final String senderName = sender.calcDisplayname();
    final String roomName = event.room.getLocalizedDisplayname(
      MatrixLocals(l10n),
    );
    final String title = event.room.isDirectChat
        ? senderName
        : '$senderName · $roomName';
    final String body = event.calcLocalizedBody(
      MatrixLocals(l10n),
      plaintextBody: true,
      hideReply: true,
      hideEdit: true,
      removeMarkdown: true,
    );
    final avatarUrl = event.room.avatar;
    final LinuxNotificationIcon? linuxIcon = await _linuxNotificationIcon(
      sender.avatarUrl ?? avatarUrl,
      event.room.isDirectChat || sender.avatarUrl != null || avatarUrl == null
          ? senderName
          : roomName,
    );

    const size = 128;
    const thumbnailMethod = ThumbnailMethod.crop;

    if (kIsWeb && avatarUrl != null) {
      // Pre-cache so that we can later just set the thumbnail uri as icon:
      try {
        await client.downloadMxcCached(
          avatarUrl,
          width: size,
          height: size,
          thumbnailMethod: thumbnailMethod,
          isThumbnail: true,
          rounded: true,
        );
      } catch (e, s) {
        Logs().d('Unable to pre-download avatar for web notification', e, s);
      }
    }

    final id =
        PlatformInfos.isMacOS || PlatformInfos.isIOS || PlatformInfos.isWeb
        ? '${client.clientName}_${roomId}_${event.eventId}'.hashCode
        : '${client.clientName}_$roomId'.hashCode;

    final unreadRooms = client.rooms.where((r) => r.isUnreadOrInvited).length;

    if (kIsWeb && AppSettings.webNotificationSound.value) _audioPlayer.play();

    await FlutterLocalNotificationsPlugin().show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        linux: LinuxNotificationDetails(
          icon: linuxIcon,
          sound: ThemeLinuxSound('message-new-instant'),
          actions: switch (event.type) {
            EventTypes.Message ||
            EventTypes.Encrypted ||
            EventTypes.Sticker => [
              LinuxNotificationAction(
                key: FluffyChatNotificationActions.markAsRead.name,
                label: l10n.notificationMarkRead,
              ),
              LinuxNotificationAction(
                key: FluffyChatNotificationActions.doNotDisturb.name,
                label: l10n.doNotDisturb,
              ),
            ],
            RtcNotificationContent.eventType => [
              LinuxNotificationAction(
                key: FluffyChatNotificationActions.enterCall.name,
                label: l10n.enterCall,
              ),
            ],
            _ => [],
          },
        ),
        windows: WindowsNotificationDetails(timestamp: event.originServerTs),
        macOS: DarwinNotificationDetails(
          badgeNumber: unreadRooms,
          threadIdentifier: '${client.clientName}_$roomId',
        ),
        web: WebNotificationDetails(
          renotify: true,
          iconUrl: kIsWeb
              ? await avatarUrl?.getThumbnailUri(
                  client,
                  width: size,
                  height: size,
                  method: thumbnailMethod,
                )
              : null,
          timestamp: event.originServerTs,
        ),
      ),
      payload: FluffyChatPushPayload(
        client.clientName,
        event.room.id,
        event.eventId,
      ).toString(),
    );
  }

  static final Map<String, LinuxRawIconData> _linuxAvatarCache = {};

  static const int _linuxIconSize = 128;

  Future<LinuxNotificationIcon?> _linuxNotificationIcon(
    Uri? avatarUrl,
    String fallbackName,
  ) async {
    if (!PlatformInfos.isLinux) return null;

    final String cacheKey = avatarUrl?.toString() ?? 'initials:$fallbackName';
    final LinuxRawIconData? cached = _linuxAvatarCache[cacheKey];
    if (cached != null) return ByteDataLinuxIcon(cached);

    ui.Image? image;
    if (avatarUrl != null) {
      try {
        final Uint8List pngBytes = await client.downloadMxcCached(
          avatarUrl,
          width: _linuxIconSize,
          height: _linuxIconSize,
          thumbnailMethod: ThumbnailMethod.crop,
          isThumbnail: true,
          rounded: true,
        );
        final ui.Codec codec = await ui.instantiateImageCodec(pngBytes);
        final ui.FrameInfo frame = await codec.getNextFrame();
        image = frame.image;
      } catch (e, s) {
        Logs().w('Unable to download avatar for Linux notification', e, s);
      }
    }
    image ??= await _renderInitialsAvatar(fallbackName);

    final ByteData? rgba = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (rgba == null) return null;

    final LinuxRawIconData iconData = LinuxRawIconData(
      data: rgba.buffer.asUint8List(),
      width: image.width,
      height: image.height,
      channels: 4,
      hasAlpha: true,
    );
    _linuxAvatarCache[cacheKey] = iconData;

    return ByteDataLinuxIcon(iconData);
  }

  Future<ui.Image> _renderInitialsAvatar(String name) async {
    final String trimmed = name.trim();
    final List<String> words = trimmed.split(' ');
    final String letters = trimmed.isEmpty
        ? '@'
        : words.length <= 1
        ? trimmed.characters.first
        : '${words.first.characters.first}${words.last.characters.first}';
    final ColorScheme colors = letters.colorScheme;
    const double size = 128;

    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);
    canvas.drawCircle(
      const Offset(size / 2, size / 2),
      size / 2,
      Paint()..color = colors.primaryContainer,
    );

    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: letters,
        style: TextStyle(
          fontFamily: 'RobotoMono',
          color: colors.onPrimaryContainer,
          fontSize: (size / 2.5).roundToDouble(),
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset((size - painter.width) / 2, (size - painter.height) / 2),
    );

    return recorder.endRecording().toImage(size.toInt(), size.toInt());
  }
}
