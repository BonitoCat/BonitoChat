// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/related_events_extension.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Returns the event ID of the thread which the user has selected.
Future<String?> showThreadsDialog(BuildContext context, Room room) =>
    showAdaptiveBottomSheet<String>(
      context: context,
      builder: (_) => ThreadsDialog(room: room),
    );

class ThreadsDialog extends StatefulWidget {
  final Room room;

  const ThreadsDialog({required this.room, super.key});

  @override
  State<ThreadsDialog> createState() => _ThreadsDialogState();
}

class _ThreadsDialogState extends State<ThreadsDialog> {
  final List<ThreadSummary> _threads = [];
  String? _nextBatch;
  bool _isLoading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_isLoading) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final page = await widget.room.loadThreads(from: _nextBatch);
      if (!mounted) return;
      setState(() {
        _threads.addAll(page.threads);
        _nextBatch = page.nextBatch;
      });
    } catch (e, s) {
      Logs().w('Unable to load threads', e, s);
      if (!mounted) return;
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Widget _buildFooter(BuildContext context) {
    final l10n = L10n.of(context);
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
    }

    final error = _error;
    if (error != null) {
      return ListTile(
        title: Text(error.toLocalizedString(context)),
        trailing: TextButton(onPressed: _load, child: Text(l10n.tryAgain)),
      );
    }
    if (_threads.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Text(l10n.noThreadsYet, textAlign: TextAlign.center),
      );
    }
    if (_nextBatch == null) return const SizedBox.shrink();

    return Center(
      child: TextButton(onPressed: _load, child: Text(l10n.loadMore)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(L10n.of(context).threads),
      leading: CloseButton(
        onPressed: Navigator.of(context, rootNavigator: false).pop,
      ),
    ),
    body: ListView.builder(
      itemCount: _threads.length + 1,
      itemBuilder: (context, i) => i == _threads.length
          ? _buildFooter(context)
          : _ThreadListTile(
              thread: _threads[i],
              onTap: () => Navigator.of(
                context,
                rootNavigator: false,
              ).pop(_threads[i].root.eventId),
            ),
    ),
  );
}

class _ThreadListTile extends StatelessWidget {
  final ThreadSummary thread;
  final VoidCallback onTap;

  const _ThreadListTile({required this.thread, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locals = MatrixLocals(L10n.of(context));
    final sender = thread.root.senderFromMemoryOrFallback;
    final latestEvent = thread.latestEvent;

    return ListTile(
      onTap: onTap,
      leading: Avatar(
        mxContent: sender.avatarUrl,
        name: sender.calcDisplayname(),
        client: thread.root.room.client,
      ),
      title: Text(
        thread.root.calcLocalizedBody(
          locals,
          hideReply: true,
          plaintextBody: true,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: thread.isUnread
            ? const TextStyle(fontWeight: FontWeight.bold)
            : null,
      ),
      subtitle: latestEvent == null
          ? null
          : Text(
              '${latestEvent.senderFromMemoryOrFallback.calcDisplayname()}: ${latestEvent.calcLocalizedBody(locals, hideReply: true, plaintextBody: true)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: Column(
        mainAxisAlignment: .center,
        crossAxisAlignment: .end,
        children: [
          Text(
            thread.lastActivity.localizedTimeShort(context),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Badge(
            label: Text(thread.replyCount.toString()),
            backgroundColor: thread.isUnread
                ? theme.colorScheme.primary
                : theme.colorScheme.surfaceContainerHighest,
            textColor: thread.isUnread
                ? theme.colorScheme.onPrimary
                : theme.colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}
