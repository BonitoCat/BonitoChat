import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/client_chooser_button.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class UserPanel extends StatelessWidget {
  final ChatListController controller;

  const UserPanel(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Client client = Matrix.of(context).client;
    final String? userId = client.userID;

    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: FutureBuilder<Profile>(
              future: client.isLogged() ? client.fetchOwnProfile() : null,
              builder: (context, snapshot) {
                final String name =
                    snapshot.data?.displayName ?? userId?.localpart ?? '';

                return ClientChooserButton(
                  controller,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      children: [
                        Avatar(
                          mxContent: snapshot.data?.avatarUrl,
                          name: name,
                          size: 34,
                          presenceUserId: userId,
                          presenceBackgroundColor:
                              theme.colorScheme.surfaceContainerLowest,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                              Text(
                                userId ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          IconButton(
            tooltip: L10n.of(context).settings,
            visualDensity: VisualDensity.compact,
            iconSize: 20,
            color: theme.colorScheme.onSurfaceVariant,
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.go('/rooms/settings'),
          ),
        ],
      ),
    );
  }
}
