import 'dart:async';

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/discord_emoji_picker.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

abstract class MessageActionDelegate {
  bool get canSendMessages;

  void replyToEvent(Event event);

  bool canEditEvent(Event event);

  void startEditingEvent(Event event);

  bool canRedactEvent(Event event);

  Future<void> redactEvent(Event event, {bool confirm = true});

  bool canPinEvent(Event event);

  bool isEventPinned(Event event);

  void togglePinEvent(Event event);

  bool canReplyInThread(Event event);

  void replyInThread(Event event);

  Future<void> forwardEvent(Event event);

  void copyEvent(Event event);

  Future<void> reportEvent(Event event);

  void showEventInfo(Event event);

  bool isEventEdited(Event event);

  Future<void> showEditHistory(Event event);

  Future<void> toggleReaction(Event event, String emoji);

  Future<void> resendFailedEvent(Event event);

  Future<void> deleteFailedEvent(Event event);
}

enum MessageAction {
  addReaction,
  edit,
  reply,
  thread,
  forward,
  pin,
  copy,
  download,
  editHistory,
  info,
  delete,
  report,
  retry,
  deleteFailed,
}

abstract class ShiftKeyState {
  static final ValueNotifier<bool> pressed = ValueNotifier<bool>(false);
  static bool _initialized = false;

  static void ensureInitialized() {
    if (_initialized) return;

    _initialized = true;
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  static bool _handleKeyEvent(KeyEvent _) {
    pressed.value = HardwareKeyboard.instance.isShiftPressed;
    return false;
  }
}

const Set<String> _fileMessageTypes = <String>{
  MessageTypes.Video,
  MessageTypes.Image,
  MessageTypes.Sticker,
  MessageTypes.Audio,
  MessageTypes.File,
};

bool _hasText(Event event) =>
    event.type == EventTypes.Message &&
    !_fileMessageTypes.contains(event.messageType);

List<MessageAction> availableMessageActions(
  Event event,
  MessageActionDelegate delegate,
) {
  if (event.status.isError) {
    return <MessageAction>[MessageAction.retry, MessageAction.deleteFailed];
  }
  if (!event.status.isSent) return <MessageAction>[];
  if (event.redacted) return <MessageAction>[MessageAction.info];

  final bool canSend = delegate.canSendMessages;
  return <MessageAction>[
    if (canSend) MessageAction.addReaction,
    if (delegate.canEditEvent(event)) MessageAction.edit,
    if (canSend) MessageAction.reply,
    if (delegate.canReplyInThread(event)) MessageAction.thread,
    MessageAction.forward,
    if (delegate.canPinEvent(event)) MessageAction.pin,
    if (_hasText(event)) MessageAction.copy,
    if (_fileMessageTypes.contains(event.messageType)) MessageAction.download,
    if (delegate.isEventEdited(event)) MessageAction.editHistory,
    MessageAction.info,
    if (delegate.canRedactEvent(event)) MessageAction.delete,
    MessageAction.report,
  ];
}

List<String> quickReactions() {
  final List<String> result = <String>[];
  for (final String emoji in <String>[
    ...DiscordEmojiPicker.recentEmojis,
    ...AppConfig.defaultReactions,
  ]) {
    if (result.contains(emoji)) continue;

    result.add(emoji);
    if (result.length == 3) break;
  }

  return result;
}

IconData _actionIcon(MessageAction action, bool pinned) => switch (action) {
  MessageAction.addReaction => Icons.add_reaction_outlined,
  MessageAction.edit => Icons.edit_outlined,
  MessageAction.reply => Icons.reply_outlined,
  MessageAction.thread => Icons.forum_outlined,
  MessageAction.forward => Icons.shortcut_outlined,
  MessageAction.pin => pinned ? Icons.push_pin : Icons.push_pin_outlined,
  MessageAction.copy => Icons.copy_outlined,
  MessageAction.download => Icons.download_outlined,
  MessageAction.editHistory => Icons.history_outlined,
  MessageAction.info => Icons.info_outlined,
  MessageAction.delete => Icons.delete_outlined,
  MessageAction.report => Icons.flag_outlined,
  MessageAction.retry => Icons.refresh_outlined,
  MessageAction.deleteFailed => Icons.delete_outlined,
};

String _actionLabel(L10n l10n, MessageAction action, bool pinned) =>
    switch (action) {
      MessageAction.addReaction => l10n.addReaction,
      MessageAction.edit => l10n.edit,
      MessageAction.reply => l10n.reply,
      MessageAction.thread => l10n.replyInThread,
      MessageAction.forward => l10n.forward,
      MessageAction.pin => pinned ? l10n.unpin : l10n.pinMessage,
      MessageAction.copy => l10n.copyText,
      MessageAction.download => l10n.downloadFile,
      MessageAction.editHistory => l10n.editHistory,
      MessageAction.info => l10n.messageInfo,
      MessageAction.delete => l10n.redactMessage,
      MessageAction.report => l10n.reportMessage,
      MessageAction.retry => l10n.tryToSendAgain,
      MessageAction.deleteFailed => l10n.delete,
    };

bool _isDestructive(MessageAction action) => <MessageAction>{
  MessageAction.delete,
  MessageAction.report,
  MessageAction.deleteFailed,
}.contains(action);

Future<void> showReactionPicker(
  BuildContext context,
  Event event,
  MessageActionDelegate delegate,
) => showDialog<void>(
  context: context,
  useRootNavigator: true,
  builder: (BuildContext dialogContext) => Dialog(
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: 440,
      height: 440,
      child: DiscordEmojiPicker(
        onClose: () => Navigator.of(dialogContext).pop(),
        onSelected: (Emoji emoji, bool keepOpen) {
          delegate.toggleReaction(event, emoji.emoji);
          if (keepOpen) return;

          Navigator.of(dialogContext).pop();
        },
      ),
    ),
  ),
);

Future<void> performMessageAction(
  BuildContext context,
  Event event,
  MessageActionDelegate delegate,
  MessageAction action, {
  bool skipConfirmation = false,
}) async {
  switch (action) {
    case MessageAction.addReaction:
      await showReactionPicker(context, event, delegate);
    case MessageAction.edit:
      delegate.startEditingEvent(event);
    case MessageAction.reply:
      delegate.replyToEvent(event);
    case MessageAction.thread:
      delegate.replyInThread(event);
    case MessageAction.forward:
      await delegate.forwardEvent(event);
    case MessageAction.pin:
      delegate.togglePinEvent(event);
    case MessageAction.copy:
      delegate.copyEvent(event);
    case MessageAction.download:
      await event.saveFile(context);
    case MessageAction.editHistory:
      await delegate.showEditHistory(event);
    case MessageAction.info:
      delegate.showEventInfo(event);
    case MessageAction.delete:
      await delegate.redactEvent(event, confirm: !skipConfirmation);
    case MessageAction.report:
      await delegate.reportEvent(event);
    case MessageAction.retry:
      await delegate.resendFailedEvent(event);
    case MessageAction.deleteFailed:
      await delegate.deleteFailedEvent(event);
  }
}

Future<void> showMessageContextMenu(
  BuildContext context,
  Event event,
  MessageActionDelegate delegate,
  Offset globalPosition,
) async {
  final List<MessageAction> actions = availableMessageActions(event, delegate);
  if (actions.isEmpty) return;

  final ThemeData theme = Theme.of(context);
  final L10n l10n = L10n.of(context);
  final bool pinned = delegate.isEventPinned(event);
  final RenderBox overlay =
      Overlay.of(context, rootOverlay: true).context.findRenderObject()
          as RenderBox;
  final Offset local = overlay.globalToLocal(globalPosition);

  final MessageAction? action = await showMenu<MessageAction>(
    context: context,
    useRootNavigator: true,
    position: RelativeRect.fromLTRB(
      local.dx,
      local.dy,
      overlay.size.width - local.dx,
      overlay.size.height - local.dy,
    ),
    items: [
      for (final MessageAction action in actions)
        PopupMenuItem<MessageAction>(
          value: action,
          height: 40,
          child: Row(
            children: [
              Icon(
                _actionIcon(action, pinned),
                size: 20,
                color: _isDestructive(action) ? theme.colorScheme.error : null,
              ),
              const SizedBox(width: 12),
              Text(
                _actionLabel(l10n, action, pinned),
                style: _isDestructive(action)
                    ? TextStyle(color: theme.colorScheme.error)
                    : null,
              ),
            ],
          ),
        ),
    ],
  );
  if (action == null) return;
  if (!context.mounted) return;

  await performMessageAction(context, event, delegate, action);
}

Future<void> showMessageActionsSheet(
  BuildContext context,
  Event event,
  MessageActionDelegate delegate,
) async {
  final List<MessageAction> actions = availableMessageActions(event, delegate);
  if (actions.isEmpty) return;

  HapticFeedback.heavyImpact();
  await DiscordEmojiPicker.preloadRecents();
  if (!context.mounted) return;

  final ThemeData theme = Theme.of(context);
  final L10n l10n = L10n.of(context);
  final bool pinned = delegate.isEventPinned(event);
  final bool canReact = actions.contains(MessageAction.addReaction);

  final MessageAction? action = await showModalBottomSheet<MessageAction>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canReact)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final String emoji in quickReactions())
                      IconButton.filledTonal(
                        iconSize: 24,
                        icon: Text(emoji, style: const TextStyle(fontSize: 24)),
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          DiscordEmojiPicker.rememberRecent(emoji);
                          delegate.toggleReaction(event, emoji);
                        },
                      ),
                    IconButton.filledTonal(
                      tooltip: l10n.addReaction,
                      icon: const Icon(Icons.add_reaction_outlined),
                      onPressed: () => Navigator.of(
                        sheetContext,
                      ).pop(MessageAction.addReaction),
                    ),
                  ],
                ),
              ),
            for (final MessageAction action in actions)
              if (action != MessageAction.addReaction)
                ListTile(
                  leading: Icon(
                    _actionIcon(action, pinned),
                    color: _isDestructive(action)
                        ? theme.colorScheme.error
                        : null,
                  ),
                  title: Text(
                    _actionLabel(l10n, action, pinned),
                    style: _isDestructive(action)
                        ? TextStyle(color: theme.colorScheme.error)
                        : null,
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(action),
                ),
          ],
        ),
      ),
    ),
  );
  if (action == null) return;
  if (!context.mounted) return;

  await performMessageAction(context, event, delegate, action);
}

class MessageHoverActions extends StatefulWidget {
  final Event event;
  final MessageActionDelegate? delegate;
  final Widget Function(BuildContext context, bool hovered) builder;

  const MessageHoverActions({
    required this.event,
    required this.delegate,
    required this.builder,
    super.key,
  });

  @override
  State<MessageHoverActions> createState() => _MessageHoverActionsState();
}

class _MessageHoverActionsState extends State<MessageHoverActions> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();

  bool _overMessage = false;
  bool _overToolbar = false;
  bool _menuOpen = false;
  Timer? _hideTimer;

  bool get _hovered => _overMessage || _overToolbar || _menuOpen;

  @override
  void initState() {
    super.initState();
    ShiftKeyState.ensureInitialized();
    DiscordEmojiPicker.preloadRecents();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  bool get _hasActions {
    final MessageActionDelegate? delegate = widget.delegate;
    if (delegate == null) return false;

    return availableMessageActions(widget.event, delegate).isNotEmpty;
  }

  void _refresh() {
    if (!mounted) return;

    if (_hovered) {
      _hideTimer?.cancel();
      _hideTimer = null;
      if (_hasActions && !_portal.isShowing) _portal.show();
      setState(() {});
      return;
    }

    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      if (_hovered) return;

      if (_portal.isShowing) _portal.hide();
      setState(() {});
    });
  }

  void _setOverMessage(bool value) {
    if (_overMessage == value) return;

    _overMessage = value;
    _refresh();
  }

  void _setOverToolbar(bool value) {
    if (_overToolbar == value) return;

    _overToolbar = value;
    _refresh();
  }

  void _setMenuOpen(bool value) {
    _menuOpen = value;
    _refresh();
  }

  void _onSecondaryTap(TapUpDetails details) {
    final MessageActionDelegate? delegate = widget.delegate;
    if (delegate == null) return;

    showMessageContextMenu(
      context,
      widget.event,
      delegate,
      details.globalPosition,
    );
  }

  @override
  Widget build(BuildContext context) {
    final MessageActionDelegate? delegate = widget.delegate;

    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (BuildContext overlayContext) => Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topRight,
            followerAnchor: Alignment.topRight,
            offset: const Offset(-16, -18),
            child: MouseRegion(
              onEnter: (_) => _setOverToolbar(true),
              onExit: (_) => _setOverToolbar(false),
              child: delegate == null
                  ? const SizedBox.shrink()
                  : _MessageToolbar(
                      event: widget.event,
                      delegate: delegate,
                      hostContext: context,
                      onMenuOpenChanged: _setMenuOpen,
                    ),
            ),
          ),
        ),
        child: MouseRegion(
          onEnter: (_) => _setOverMessage(true),
          onExit: (_) => _setOverMessage(false),
          child: GestureDetector(
            onSecondaryTapUp: delegate == null ? null : _onSecondaryTap,
            child: widget.builder(context, _hovered),
          ),
        ),
      ),
    );
  }
}

class _MessageToolbar extends StatelessWidget {
  final Event event;
  final MessageActionDelegate delegate;
  final BuildContext hostContext;
  final void Function(bool open) onMenuOpenChanged;

  const _MessageToolbar({
    required this.event,
    required this.delegate,
    required this.hostContext,
    required this.onMenuOpenChanged,
  });

  Future<void> _run(MessageAction action, {bool shift = false}) async {
    if (!hostContext.mounted) return;

    onMenuOpenChanged(true);
    try {
      await performMessageAction(
        hostContext,
        event,
        delegate,
        action,
        skipConfirmation: shift,
      );
    } finally {
      onMenuOpenChanged(false);
    }
  }

  Future<void> _openMore(BuildContext buttonContext) async {
    final RenderBox? box = buttonContext.findRenderObject() as RenderBox?;
    if (box == null) return;
    if (!hostContext.mounted) return;

    final Offset position = box.localToGlobal(
      Offset(box.size.width, box.size.height),
    );
    onMenuOpenChanged(true);
    try {
      await showMessageContextMenu(hostContext, event, delegate, position);
    } finally {
      onMenuOpenChanged(false);
    }
  }

  void _react(String emoji) {
    DiscordEmojiPicker.rememberRecent(emoji);
    delegate.toggleReaction(event, emoji);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final L10n l10n = L10n.of(context);
    final List<MessageAction> actions = availableMessageActions(
      event,
      delegate,
    );
    final bool pinned = delegate.isEventPinned(event);

    return ValueListenableBuilder<bool>(
      valueListenable: ShiftKeyState.pressed,
      builder: (BuildContext context, bool shift, _) {
        final List<Widget> buttons = <Widget>[];

        void addAction(MessageAction action) {
          if (!actions.contains(action)) return;

          buttons.add(
            _ToolbarButton(
              tooltip: _actionLabel(l10n, action, pinned),
              color: _isDestructive(action) ? theme.colorScheme.error : null,
              onPressed: () => _run(action, shift: shift),
              child: Icon(_actionIcon(action, pinned), size: 20),
            ),
          );
        }

        if (event.status.isError) {
          addAction(MessageAction.retry);
          addAction(MessageAction.deleteFailed);
        } else {
          if (shift && actions.contains(MessageAction.addReaction)) {
            for (final String emoji in quickReactions()) {
              buttons.add(
                _ToolbarButton(
                  tooltip: emoji,
                  onPressed: () => _react(emoji),
                  child: Text(emoji, style: const TextStyle(fontSize: 18)),
                ),
              );
            }
          }
          addAction(MessageAction.addReaction);
          addAction(MessageAction.edit);
          addAction(MessageAction.reply);
          if (shift) {
            addAction(MessageAction.thread);
            addAction(MessageAction.forward);
            addAction(MessageAction.pin);
            addAction(MessageAction.copy);
            addAction(MessageAction.download);
            addAction(MessageAction.delete);
          }
          buttons.add(
            Builder(
              builder: (BuildContext buttonContext) => _ToolbarButton(
                tooltip: l10n.more,
                onPressed: () => _openMore(buttonContext),
                child: const Icon(Icons.more_horiz, size: 20),
              ),
            ),
          );
        }

        return Material(
          elevation: 2,
          color: theme.colorScheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
          ),
        );
      },
    );
  }
}

class _ToolbarButton extends StatelessWidget {
  final String tooltip;
  final Widget child;
  final VoidCallback onPressed;
  final Color? color;

  const _ToolbarButton({
    required this.tooltip,
    required this.child,
    required this.onPressed,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onPressed,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Center(
            child: IconTheme(
              data: IconThemeData(
                color: color ?? theme.colorScheme.onSurfaceVariant,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
