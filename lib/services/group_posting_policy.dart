class GroupMinimumMembersException implements Exception {
  const GroupMinimumMembersException();

  @override
  String toString() => GroupPostingPolicy.minimumMembersMessage;
}

class GroupPostingPolicy {
  static const int minimumMembersForContent = 3;
  static const String minimumMembersMessage =
      'This group must have at least 3 members before content can be posted through it.';

  // groups/{groupId}.members is the source of truth. Admins only count
  // if they are listed as actual members; pending requests do not count.
  static int actualMemberCount(Map<String, dynamic> group) {
    final members = group['members'];
    if (members is! List) return 0;
    return members
        .whereType<String>()
        .where((uid) => uid.trim().isNotEmpty)
        .toSet()
        .length;
  }

  static bool hasEnoughMembersForContent(Map<String, dynamic> group) =>
      actualMemberCount(group) >= minimumMembersForContent;

  static void requireMinimumMembersForContent(Map<String, dynamic> group) {
    if (!hasEnoughMembersForContent(group)) {
      throw const GroupMinimumMembersException();
    }
  }

}
