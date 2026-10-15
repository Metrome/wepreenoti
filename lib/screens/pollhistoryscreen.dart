import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:wepree_beta_3/model/polloption.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';
import 'package:wepree_beta_3/widgets/pollnote.dart';

class PollHistoryScreen extends StatelessWidget {
  final String groupId;

  const PollHistoryScreen({
    super.key,
    required this.groupId,
  });

  @override
  Widget build(BuildContext context) {
    final isDark =
        Theme.of(context).brightness == Brightness.dark;

    final textColor =
    isDark ? ThemeProvider.peach : Colors.black;

    return Container(
      decoration: BoxDecoration(
        gradient: isDark ? null : ThemeProvider.lightGradient,
        color: isDark ? Colors.black : null,
      ),
      child: DefaultTabController(
        length: 2,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: Text(
              'Poll History',
              style: TextStyle(color: textColor),
            ),
            iconTheme: IconThemeData(color: textColor),
            bottom: TabBar(
              labelColor: textColor,
              unselectedLabelColor: textColor.withOpacity(0.6),
              indicatorColor: ThemeProvider.peach,
              tabs: const [
                Tab(text: 'Active'),
                Tab(text: 'Past'),
              ],
            ),
          ),
          body: TabBarView(
            children: [
              _PollList(
                groupId: groupId,
                isActive: true,
              ),
              _PollList(
                groupId: groupId,
                isActive: false,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PollList extends StatelessWidget {
  final String groupId;
  final bool isActive;

  const _PollList({
    required this.groupId,
    required this.isActive,
  });

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      return const Center(
        child: Text('Please sign in to view polls.'),
      );
    }

    final uid = user.uid;

    final groupRef =
    FirebaseFirestore.instance.collection('groups').doc(groupId);

    final messagesRef = groupRef.collection('messages');

    // Listen to group membership as well as poll updates.
    // This keeps the eligible voter list up to date.
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: groupRef.snapshots(),
      builder: (context, groupSnapshot) {
        if (groupSnapshot.hasError) {
          return const Center(
            child: Text('Unable to load group information.'),
          );
        }

        if (!groupSnapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(),
          );
        }

        final groupData = groupSnapshot.data!.data();

        if (groupData == null) {
          return const Center(
            child: Text('This group could not be found.'),
          );
        }

        // The group's members array contains eligible group members.
        final rawMembers = groupData['members'];

        final Set<String> memberIds = rawMembers is Iterable
            ? rawMembers
            .whereType<String>()
            .where((id) => id.isNotEmpty)
            .toSet()
            : <String>{};

        // Include the admin if the schema stores adminId separately
        // and does not already include the admin in members.
        final adminId = groupData['adminId']?.toString();

        if (adminId != null && adminId.isNotEmpty) {
          memberIds.add(adminId);
        }

        return StreamBuilder<
            QuerySnapshot<Map<String, dynamic>>>(
          stream: messagesRef
              .where('type', isEqualTo: 'poll')
              .orderBy('timestamp', descending: true)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Unable to load polls.\n${snapshot.error}',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }

            if (snapshot.connectionState ==
                ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(
                child: CircularProgressIndicator(),
              );
            }

            final docs = snapshot.data?.docs ?? [];
            final now = Timestamp.now();

            final polls = docs.where((doc) {
              final data = doc.data();

              final rawExpiry = data['expiresAt'];

              final Timestamp? expiresAt =
              rawExpiry is Timestamp ? rawExpiry : null;

              final expired = expiresAt != null &&
                  expiresAt.compareTo(now) <= 0;

              final rawVotes = data['votes'];

              final Map<String, dynamic> votesMap =
              rawVotes is Map
                  ? Map<String, dynamic>.from(rawVotes)
                  : <String, dynamic>{};

              // A poll is complete only when every eligible member
              // has a recorded vote.
              //
              // An empty member list must not mark every poll complete.
              final allMembersVoted = memberIds.isNotEmpty &&
                  memberIds.every(
                        (memberId) => votesMap.containsKey(memberId),
                  );

              // Expired polls also belong in Past.
              final isPast = expired || allMembersVoted;

              return isActive ? !isPast : isPast;
            }).toList();

            if (polls.isEmpty) {
              return Center(
                child: Text(
                  isActive ? 'No active polls' : 'No past polls',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              );
            }

            return ListView.builder(
              key: PageStorageKey<String>(
                'poll-history-$groupId-'
                    '${isActive ? "active" : "past"}',
              ),
              padding: const EdgeInsets.all(16),
              itemCount: polls.length,
              itemBuilder: (context, index) {
                final doc = polls[index];
                final data = doc.data();

                final rawOptions = data['options'];

                final List<dynamic> optionsData =
                rawOptions is List ? rawOptions : <dynamic>[];

                final rawVotes = data['votes'];

                final Map<String, dynamic> votesMap =
                rawVotes is Map
                    ? Map<String, dynamic>.from(rawVotes)
                    : <String, dynamic>{};

                final List<PollOption> options =
                optionsData.whereType<Map>().map((option) {
                  final optionData =
                  Map<String, dynamic>.from(option);

                  final optionId =
                      optionData['id']?.toString() ?? '';

                  final optionText =
                      optionData['text']?.toString() ?? '';

                  final votesCount = votesMap.values
                      .where(
                        (vote) => vote?.toString() == optionId,
                  )
                      .length;

                  return PollOption(
                    id: optionId,
                    text: optionText,
                    votes: votesCount,
                  );
                }).toList();

                final rawContent = data['contentData'];

                final Map<String, dynamic>? contentData =
                rawContent is Map
                    ? Map<String, dynamic>.from(rawContent)
                    : null;

                final rawExpiry = data['expiresAt'];

                final Timestamp? expiresAt =
                rawExpiry is Timestamp ? rawExpiry : null;

                final stringVotesMap = votesMap.map(
                      (key, value) => MapEntry(
                    key,
                    value?.toString() ?? '',
                  ),
                );

                return Padding(
                  key: ValueKey<String>(doc.id),
                  padding: const EdgeInsets.only(bottom: 16),
                  child: PollMessage(
                    key: ValueKey<String>('poll-${doc.id}'),
                    groupId: groupId,
                    pollId: doc.id,
                    question:
                    data['question']?.toString() ??
                        'Approve this post?',
                    options: options,
                    votesMap: stringVotesMap,
                    userId: uid,
                    userName:
                    data['senderName']?.toString() ??
                        data['sender']?.toString() ??
                        'User',
                    uploaded: data['uploaded'] ?? false,
                    contentData: contentData,
                    expiresAt: expiresAt,
                    showResultsInitially: true,
                    onVote: (selected) async {
                      if (selected.isEmpty) return;

                      // Validate and save the vote atomically.
                      // This prevents duplicate voting when two
                      // requests from the same user race.
                      await FirebaseFirestore.instance
                          .runTransaction<void>((transaction) async {
                        final latestDoc =
                        await transaction.get(doc.reference);

                        if (!latestDoc.exists) {
                          throw StateError(
                            'This poll no longer exists.',
                          );
                        }

                        final latestData = latestDoc.data();

                        if (latestData == null) {
                          throw StateError(
                            'Unable to read this poll.',
                          );
                        }

                        final latestExpiry =
                        latestData['expiresAt'];

                        if (latestExpiry is Timestamp &&
                            latestExpiry.compareTo(
                              Timestamp.now(),
                            ) <=
                                0) {
                          throw StateError(
                            'This poll has expired.',
                          );
                        }

                        final latestUploaded =
                        latestData['uploaded'];

                        if (latestUploaded == true ||
                            latestUploaded == 'denied') {
                          throw StateError(
                            'Voting is closed for this poll.',
                          );
                        }

                        final latestRawVotes =
                        latestData['votes'];

                        final latestVotes =
                        latestRawVotes is Map
                            ? Map<String, dynamic>.from(
                          latestRawVotes,
                        )
                            : <String, dynamic>{};

                        if (latestVotes.containsKey(uid)) {
                          throw StateError(
                            'You have already voted.',
                          );
                        }

                        // Verify that the selected option still exists.
                        final latestRawOptions =
                        latestData['options'];

                        final latestOptions =
                        latestRawOptions is List
                            ? latestRawOptions
                            : <dynamic>[];

                        final validOption = latestOptions
                            .whereType<Map>()
                            .any(
                              (option) =>
                          option['id']?.toString() ==
                              selected.first,
                        );

                        if (!validOption) {
                          throw StateError(
                            'This voting option no longer exists.',
                          );
                        }

                        transaction.update(doc.reference, {
                          'votes.$uid': selected.first,
                        });
                      });
                    },
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}