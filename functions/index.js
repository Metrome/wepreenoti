const functions = require("firebase-functions");
const admin = require("firebase-admin");
admin.initializeApp();

/**
 * USER CHAT NOTIFICATIONS
 */

exports.onUserMessage = functions.firestore
    .document("chats/{chatId}/messages/{messageId}")
    .onCreate(async (snap, context) => {
      const data = snap.data();
      if (!data || !data.senderId) return;

      const db = admin.firestore();
      const chatId = context.params.chatId;

      // Find the recipient from the chat document.
      const chatSnap = await db.collection("chats").doc(chatId).get();
      if (!chatSnap.exists) return;

      const users = chatSnap.data().users || [];
      const receiverId =
      data.receiverId ||
      users.find((uid) => uid !== data.senderId);

      if (!receiverId || receiverId === data.senderId) return;

      // Get the recipient's registered FCM tokens.
      const tokensSnap = await db
          .collection("users")
          .doc(receiverId)
          .collection("tokens")
          .get();

      const tokens = [...new Set(tokensSnap.docs.map((doc) => doc.id))];
      if (tokens.length === 0) return;

      // Support text, image, voice, and sticker messages.
      let body = data.text || "";

      if (!body.trim()) {
        if (data.imageUrl) {
          body = "📷 Sent you an image";
        } else if (data.voiceUrl) {
          body = "🎤 Sent you a voice message";
        } else if (data.stickerUrl) {
          body = "🎨 Sent you a sticker";
        } else {
          body = "You received a new message";
        }
      }

      // Use the supplied sender name when available.
      const senderName = data.senderName || "New message";

      const payload = {
        notification: {
          title: senderName,
          body: body,
        },
        data: {
          type: "user_chat",
          chatId: String(chatId),
          senderId: String(data.senderId),
          senderName: String(senderName),
        },
      };

      // FCM multicast sends to a maximum of 500 tokens per request.
      for (let i = 0; i < tokens.length; i += 500) {
        const batch = tokens.slice(i, i + 500);

        const response = await admin.messaging().sendEachForMulticast({
          tokens: batch,
          ...payload,
        });

        // Remove tokens that are no longer valid.
        const invalidTokens = [];

        response.responses.forEach((result, index) => {
          if (
            !result.success &&
  result.error &&
  (
    result.error.code ===
      "messaging/registration-token-not-registered" ||
    result.error.code ===
      "messaging/invalid-registration-token"
  )
          ) {
            invalidTokens.push(batch[index]);
          }
        });

        await Promise.all(
            invalidTokens.map((token) =>
              db
                  .collection("users")
                  .doc(receiverId)
                  .collection("tokens")
                  .doc(token)
                  .delete(),
            ),
        );
      }
    });

/**
 * GROUP CHAT NOTIFICATIONS
 */
exports.onGroupMessage = functions.firestore
    .document("groups/{groupId}/messages/{messageId}")
    .onCreate(async (snap, context) => {
      const data = snap.data();
      if (!data) return;

      const groupSnap = await admin
          .firestore()
          .collection("groups")
          .doc(context.params.groupId)
          .get();

      const members = groupSnap.data().members || [];

      const memberTokens = [];

      for (const uid of members) {
        if (uid === data.senderId) continue;

        const tokensSnap = await admin
            .firestore()
            .collection("users")
            .doc(uid)
            .collection("tokens")
            .get();

        tokensSnap.forEach((d) => memberTokens.push(d.id));
      }

      if (memberTokens.length === 0) return;

      const payload = {
        notification: {
          title: data.groupName,
          body: `${data.senderName}: ${data.message}`,
        },
        data: {
          type: "group_chat",
          groupId: String(context.params.groupId),
          groupName: String(data.groupName),
        },
      };

      await admin.messaging().sendEachForMulticast({
        tokens: memberTokens,
        ...payload,
      });
    });

/**
 * CALL NOTIFICATIONS
 */
exports.onCallCreated = functions.firestore
    .document("calls/{callId}")
    .onCreate(async (snap, context) => {
      const data = snap.data();
      if (!data) return;

      // Check if receiverId is a group or a user
      const groupSnap = await admin.
          firestore().
          collection("groups").
          doc(data.receiverId).
          get();

      let tokens = [];

      if (groupSnap.exists) {
      // Group Call: Notify all members except the caller
        const members = groupSnap.data().members || [];
        for (const uid of members) {
          if (uid === data.callerId) continue;
          const tSnap = await admin.
              firestore().
              collection("users").
              doc(uid).
              collection("tokens").
              get();
          tSnap.forEach((d) => tokens.push(d.id));
        }
      } else {
      // 1v1 Call: Notify single receiver
        const tokensSnap = await admin
            .firestore()
            .collection("users")
            .doc(data.receiverId)
            .collection("tokens")
            .get();
        tokens = tokensSnap.docs.map((d) => d.id);
      }

      if (tokens.length === 0) return;

      const payload = {
        notification: {
          title: groupSnap.exists ?
          `${data.groupName} Group Call` :
          `Incoming ${data.isVideo ? "Video" : "Voice"} Call`,
          body: `${data.callerName}
          is calling ${groupSnap.exists ? "the group" : "you"}`,
        },
        data: {
          type: "call",
          callId: String(context.params.callId),
          callerId: String(data.callerId),
          callerName: String(data.callerName),
          callerPic: String(data.callerPic),
          isVideo: String(data.isVideo),
          groupId: groupSnap.exists ? String(data.receiverId) : "",
        },
        android: {
          priority: "high",
          notification: {
            channelId: "calls",
            priority: "max",
            visibility: "public",
          },
        },
      };

      await admin.messaging().sendEachForMulticast({
        tokens: Array.from(new Set(tokens)), // Deduplicate tokens
        ...payload,
      });
    });

/**
     * DELETE GROUP
     *
     * Only the group's admin can delete it.
     * Uses the Admin SDK to bypass client Firestore rules safely.
     */
exports.deleteGroup = functions.https.onCall(async (data, context) => {
  // 1. Require an authenticated caller.
  if (!context.auth) {
    throw new functions.https.HttpsError(
        "unauthenticated",
        "You must be signed in to delete a group.",
    );
  }

  const groupId = data && data.groupId;

  if (typeof groupId !== "string" || !groupId.trim()) {
    throw new functions.https.HttpsError(
        "invalid-argument",
        "A valid group ID is required.",
    );
  }

  const uid = context.auth.uid;
  const db = admin.firestore();
  const groupRef = db.collection("groups").doc(groupId);

  try {
    // 2. Verify that the group exists and the caller is its admin.
    const groupSnap = await groupRef.get();

    if (!groupSnap.exists) {
      throw new functions.https.HttpsError(
          "not-found",
          "This group no longer exists.",
      );
    }

    const groupData = groupSnap.data();

    if (groupData.adminId !== uid) {
      throw new functions.https.HttpsError(
          "permission-denied",
          "Only this group's admin can delete it.",
      );
    }

    // 3. Remove the group from member profiles.
    const members = Array.isArray(groupData.members) ?
            [...new Set(groupData.members.filter(
                (memberId) => typeof memberId === "string",
            ))] :
            [];

    for (let i = 0; i < members.length; i += 50) {
      const memberBatch = members.slice(i, i + 50);

      await Promise.all(memberBatch.map(async (memberId) => {
        const userRef = db.collection("users").doc(memberId);
        const userSnap = await userRef.get();

        if (!userSnap.exists) return;

        await userRef.update(
            "groups",
            admin.firestore.FieldValue.arrayRemove(groupId),
            new admin.firestore.FieldPath(
                "groupNotifications",
                groupId,
            ),
            admin.firestore.FieldValue.delete(),
        );
      }));
    }

    // 4. Delete the group's posts, loops and quotes.
    // recursiveDelete also removes their nested subcollections.
    const contentCollections = ["posts", "loops", "quotes"];

    for (const collectionName of contentCollections) {
      const contentSnap = await db
          .collection(collectionName)
          .where("groupId", "==", groupId)
          .get();

      for (let i = 0; i < contentSnap.docs.length; i += 20) {
        const docs = contentSnap.docs.slice(i, i + 20);

        await Promise.all(
            docs.map((doc) => db.recursiveDelete(doc.ref)),
        );
      }
    }

    // 5. Delete the group and its nested messages, joinRequests,
    // and any other subcollections.
    await db.recursiveDelete(groupRef);

    return {
      success: true,
      message: "Group deleted successfully.",
      groupId: groupId,
    };
  } catch (error) {
    console.error("deleteGroup failed:", {
      groupId: groupId,
      uid: uid,
      error: error.message,
    });

    // Preserve meaningful errors returned above.
    if (error instanceof functions.https.HttpsError) {
      throw error;
    }

    throw new functions.https.HttpsError(
        "internal",
        "The group could not be fully deleted. Please try again.",
    );
  }
});


/**
 * EVERY notification inserted into the in-app notification panel
 * also produces a system push. This does NOT send on reads/updates.
 * The source flag overrides the event type on the Flutter side.
 */
exports.pushPanelNotification = functions.firestore
    .document("users/{userId}/notifications/{notificationId}")
    .onCreate(async (snap, context) => {
      const notification = snap.data();
      if (!notification) return null;

      const userId = context.params.userId;
      const notificationId = context.params.notificationId;
      const db = admin.firestore();
      const tokensSnapshot = await db.collection("users").doc(userId)
          .collection("tokens").get();
      const tokens = [...new Set(tokensSnapshot.docs.map((doc) => doc.id))]
          .filter(Boolean);
      if (tokens.length === 0) return null;

      const body = String(notification.message ||
          "You have a new notification.");
      const type = String(notification.type || "activity");
      const payload = {
        notification: {
          title: "Wepree",
          body: body,
        },
        data: {
          source: "notification_panel",
          type: type,
          notificationId: String(notificationId),
          message: body,
        },
        android: {
          priority: "high",
          notification: {
            channelId: "high_importance_channel",
          },
        },
        apns: {
          payload: {aps: {sound: "default"}},
        },
      };

      for (let i = 0; i < tokens.length; i += 500) {
        const batch = tokens.slice(i, i + 500);
        const response = await admin.messaging().sendEachForMulticast({
          tokens: batch,
          ...payload,
        });
        await Promise.all(response.responses.map(async (result, index) => {
          const code = result.error && result.error.code;
          if (!result.success && (
            code === "messaging/registration-token-not-registered" ||
            code === "messaging/invalid-registration-token")) {
            await db.collection("users").doc(userId)
                .collection("tokens").doc(batch[index]).delete();
          }
        }));
      }
      return null;
    });
