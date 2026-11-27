
const admin = require("firebase-admin");

async function resolveExpiredPolls() {
  const db = admin.firestore();
  const now = admin.firestore.Timestamp.now();

  const snapshot = await db
    .collectionGroup("messages")
    .where("expiresAt", "<=", now)
    .get();

  let resolved = 0;
  let failed = 0;

  for (const doc of snapshot.docs) {
    const path = doc.ref.path.split("/");

    if (
      path.length !== 4 ||
      path[0] !== "groups" ||
      path[2] !== "messages" ||
      doc.data().type !== "poll"
    ) {
      continue;
    }

    try {
      const changed = await resolvePoll(db, doc.ref);
      if (changed) resolved++;
    } catch (error) {
      failed++;
      console.error(
        `Poll resolution failed: ${doc.id}`,
        error
      );
    }
  }

  console.log(`Polls resolved: ${resolved}, failed: ${failed}`);

  return { resolved, failed };
}

async function resolvePoll(db, pollRef) {
  const groupRef = pollRef.parent.parent;

  return db.runTransaction(async (tx) => {
    const groupSnap = await tx.get(groupRef);
    const pollSnap = await tx.get(pollRef);

    if (!groupSnap.exists || !pollSnap.exists) {
      return false;
    }

    const group = groupSnap.data();
    const poll = pollSnap.data();

    if (
      poll.type !== "poll" ||
      poll.uploaded === true ||
      poll.uploaded === "denied" ||
      ["approved", "denied", "awaiting_admin",
       "approved_missing_content"].includes(poll.status)
    ) {
      return false;
    }

    if (
      !poll.expiresAt ||
      typeof poll.expiresAt.toMillis !== "function" ||
      poll.expiresAt.toMillis() > Date.now()
    ) {
      return false;
    }

    const adminId = String(
      group.adminId || group.admin || ""
    );

    const admins = new Set([
      adminId,
      ...(Array.isArray(group.adminIds)
        ? group.adminIds.map(String)
        : []),
    ].filter(Boolean));

    const members = new Set([
      ...(Array.isArray(group.members)
        ? group.members.map(String)
        : []),
      ...admins,
    ].filter(Boolean));

    const votes = poll.votes || {};

    let yes = 0;
    let no = 0;

    for (const member of members) {
      if (votes[member] === "yes") yes++;
      if (votes[member] === "no") no++;
    }

    const serverTime =
      admin.firestore.FieldValue.serverTimestamp;

    const changes = {
      expiresAt: null,
      votingClosedAt: serverTime(),
      yesCount: yes,
      noCount: no,
      eligibleMemberCount: members.size,
    };

    // Tie: wait for an administrator.
    if (yes === no) {
      tx.update(pollRef, {
        ...changes,
        status: "awaiting_admin",
        uploaded: false,
      });

      // Deterministic notification IDs prevent duplicates.
      for (const uid of admins) {
        const notificationRef = db
          .collection("users")
          .doc(uid)
          .collection("notifications")
          .doc(`poll_tie_${groupRef.id}_${pollRef.id}`);

        tx.set(notificationRef, {
          type: "poll_tie_admin",
          groupId: groupRef.id,
          pollId: pollRef.id,
          message: "A poll ended in a tie. Your decision is required.",
          timestamp: serverTime(),
          isRead: false,
        });
      }

      return true;
    }

    // Rejected content.
    if (no > yes) {
      tx.update(pollRef, {
        ...changes,
        status: "denied",
        uploaded: "denied",
        decidedAt: serverTime(),
        decisionReason: "timer_expired",
      });

      return true;
    }

    // Approved content.
    const rawContent = poll.contentData;

    if (
      !rawContent ||
      typeof rawContent !== "object" ||
      Array.isArray(rawContent) ||
      Object.keys(rawContent).length === 0
    ) {
      tx.update(pollRef, {
        ...changes,
        status: "approved_missing_content",
        uploaded: false,
        decidedAt: serverTime(),
        decisionReason: "timer_expired",
      });

      return true;
    }

    const content = { ...rawContent };

    const collection = String(
      content.type || "posts"
    ).toLowerCase();

    if (!["posts", "loops", "quotes"].includes(collection)) {
      throw new Error(`Invalid content type: ${collection}`);
    }

    // Preserve anonymous group behaviour.
    if (String(group.type || "").toLowerCase() === "anonymous") {
      content.showHandle = false;
      content.userHandle = "";
      content.userEmail = "";
      content.senderPic = "";
      content.user =
        content.anonymousAlias || "Anonymous member";
      content.groupType = "anonymous";
    }

    delete content.expiresAt;

    content.timestamp = serverTime();
    content.groupId = groupRef.id;

    // Match the Dart service's deterministic ID.
    const postId = `poll_${groupRef.id}_${pollRef.id}`;

    const postRef = db
      .collection(collection)
      .doc(postId);

    tx.set(postRef, content);

    tx.update(pollRef, {
      ...changes,
      status: "approved",
      uploaded: true,
      decidedAt: serverTime(),
      decisionReason: "timer_expired",
      publishedPostId: postId,
      publishedCollection: collection,
    });

    return true;
  });
}

module.exports = { resolveExpiredPolls };
