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
