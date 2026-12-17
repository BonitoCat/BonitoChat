// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/glob_pattern.dart';
import 'package:matrix/matrix.dart';

/// Subscribed moderation policy lists:
/// https://spec.matrix.org/v1.16/client-server-api/#moderation-policy-lists
abstract class PolicyListEvents {
  static const String accountDataType = 'dev.bonito.policy_lists';
  static const Set<String> userRules = {
    'm.policy.rule.user',
    'm.room.rule.user',
    'org.matrix.mjolnir.rule.user',
  };
  static const Set<String> serverRules = {
    'm.policy.rule.server',
    'm.room.rule.server',
    'org.matrix.mjolnir.rule.server',
  };
  static const Set<String> allRules = {...userRules, ...serverRules};
  static const Set<String> banRecommendations = {
    'm.ban',
    'org.matrix.mjolnir.ban',
  };
}

class _RuleSet {
  final Set<String> _literals = {};
  final List<GlobPattern> _globs = [];

  void add(String entity) {
    if (GlobPattern.isLiteral(entity)) {
      _literals.add(entity.toLowerCase());
      return;
    }
    _globs.add(GlobPattern(entity));
  }

  bool matches(String input) =>
      _literals.contains(input.toLowerCase()) ||
      _globs.any((glob) => glob.matches(input));
}

class _PolicyMatcher {
  final _RuleSet _users = _RuleSet();
  final _RuleSet _servers = _RuleSet();
  final Map<String, bool> _cache = {};

  _PolicyMatcher(Iterable<Room> policyRooms) {
    for (final room in policyRooms) {
      for (final (type, entity) in room.policyRules) {
        (PolicyListEvents.userRules.contains(type) ? _users : _servers).add(
          entity,
        );
      }
    }
  }

  bool matches(String userId) => _cache[userId] ??= _matches(userId);

  bool _matches(String userId) {
    if (_users.matches(userId)) return true;

    final server = serverNameOf(userId);
    return server != null && _servers.matches(server);
  }
}

final Expando<_PolicyMatcher> _matchers = Expando();
final Expando<bool> _isListening = Expando();

extension PolicyListRoomExtension on Room {
  /// Type and entity of all rules which recommend a ban.
  Iterable<(String, String)> get policyRules sync* {
    for (final type in PolicyListEvents.allRules) {
      for (final event in (states[type] ?? const {}).values) {
        final entity = event.content.tryGet<String>('entity');
        final recommendation = event.content.tryGet<String>('recommendation');
        if (entity == null || entity.isEmpty) continue;
        if (!PolicyListEvents.banRecommendations.contains(recommendation)) {
          continue;
        }

        yield (type, entity);
      }
    }
  }
}

extension PolicyListClientExtension on Client {
  List<String> get policyListRoomIds =>
      accountData[PolicyListEvents.accountDataType]?.content.tryGetList<String>(
        'rooms',
      ) ??
      const [];

  Future<void> _setPolicyListRoomIds(List<String> roomIds) => setAccountData(
    userID!,
    PolicyListEvents.accountDataType,
    {'rooms': roomIds},
  );

  Future<void> subscribeToPolicyList(String roomIdOrAlias) async {
    final roomId = await joinRoom(roomIdOrAlias);
    if (getRoomById(roomId) == null) {
      await waitForRoomInSync(roomId, join: true);
    }
    if (policyListRoomIds.contains(roomId)) return;

    await _setPolicyListRoomIds([...policyListRoomIds, roomId]);
  }

  Future<void> unsubscribeFromPolicyList(String roomId) =>
      _setPolicyListRoomIds(
        policyListRoomIds.where((id) => id != roomId).toList(),
      );

  bool isBannedByPolicyList(String userId) {
    if (userId == userID) return false;
    if (policyListRoomIds.isEmpty) return false;

    _listenForPolicyChanges();
    final matcher = _matchers[this] ??= _PolicyMatcher(
      policyListRoomIds.map(getRoomById).nonNulls,
    );
    return matcher.matches(userId);
  }

  void _listenForPolicyChanges() {
    if (_isListening[this] == true) return;

    _isListening[this] = true;
    onRoomState.stream
        .where(
          (update) => PolicyListEvents.allRules.contains(update.state.type),
        )
        .listen((_) => _matchers[this] = null);
    onSync.stream
        .where(
          (update) =>
              update.accountData?.any(
                (event) => event.type == PolicyListEvents.accountDataType,
              ) ??
              false,
        )
        .listen((_) => _matchers[this] = null);
  }
}

extension PolicyListInviteExtension on Room {
  bool get isInviteBannedByPolicyList {
    if (membership != Membership.invite) return false;

    final inviter = getState(EventTypes.RoomMember, client.userID!)?.senderId;
    return inviter != null && client.isBannedByPolicyList(inviter);
  }
}
