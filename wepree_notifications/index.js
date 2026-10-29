
const express = require("express");
const admin = require("firebase-admin");

const app = express();
app.use(express.json({ limit: "100kb" }));

// Initialize Firebase Admin from Render's environment variable.
try {
  const rawCredentials = process.env.FIREBASE_SERVICE_ACCOUNT;

  if (!rawCredentials) {
    throw new Error("FIREBASE_SERVICE_ACCOUNT is missing.");
  }

  admin.initializeApp({
    credential: admin.credential.cert(JSON.parse(rawCredentials)),
  });

  console.log("Firebase Admin initialized.");
} catch (error) {
  console.error("Firebase initialization failed:", error.message);
  process.exit(1);
}

const db = admin.firestore();
const messaging = admin.messaging();

// ==========================================
// HEALTH CHECK
// ==========================================

app.get("/", (req, res) => {
  res.status(200).json({
    status: "ok",
    service: "Wepree Notifications Backend",
  });
});

// ==========================================
// SEND CHAT NOTIFICATIONS
// ==========================================

app.post("/send-notification", async (req, res) => {
  try {
    // Authenticate the caller.
    const authorization = req.headers.authorization || "";

    if (!authorization.startsWith("Bearer ")) {
      return res.status(401).json({
        error: "Missing Firebase ID token",
      });
    }

    const idToken = authorization.substring(7);
    const decoded = await admin.auth().verifyIdToken(idToken);
    const senderId = decoded.uid;

    const { chatId, messageId } = req.body || {};

    if (
      typeof chatId !== "string" ||
      typeof messageId !== "string" ||
      !chatId.trim() ||
      !messageId.trim() ||
      chatId.length > 200 ||
      messageId.length > 200
    ) {
      return res.status(400).json({
        error: "A valid chatId and messageId are required.",
      });
    }

    // Confirm that the chat exists and the sender is a participant.
    const chatRef = db.collection("chats").doc(chatId);
    const chatDoc = await chatRef.get();

    if (!chatDoc.exists) {
      return res.status(404).json({
        error: "Chat not found.",
      });
    }

    const users = chatDoc.get("users");

    if (
      !Array.isArray(users) ||
      !users.includes(senderId) ||
      users.length !== 2 ||
      users[0] === users[1]
    ) {
      return res.status(403).json({
        error: "You are not authorized to notify this chat.",
      });
    }

    const recipientId = users.find((uid) => uid !== senderId);

    if (!recipientId) {
      return res.status(400).json({
        error: "Invalid chat participants.",
      });
    }

    // Verify the message exists and was sent by the authenticated user.
    const messageDoc = await chatRef
      .collection("messages")
      .doc(messageId)
      .get();

    if (!messageDoc.exists) {
      return res.status(404).json({
        error: "Message not found.",
      });
    }

    const message = messageDoc.data();

    if (message.senderId !== senderId) {
      return res.status(403).json({
        error: "You did not send this message.",
      });
    }

    // Retrieve recipient tokens from the existing Firestore structure.
    const tokensSnapshot = await db
      .collection("users")
      .doc(recipientId)
      .collection("tokens")
      .get();

    const tokens = [
      ...new Set(
        tokensSnapshot.docs
          .map((doc) => doc.get("token") || doc.id)
          .filter(
            (token) => typeof token === "string" && token.length > 0
          )
      ),
    ];

    if (tokens.length === 0) {
      return res.status(200).json({
        success: true,
        sent: 0,
        reason: "Recipient has no registered device tokens.",
      });
    }

    // Build a preview for text, image, voice and sticker messages.
    let preview = "";

    if (message.text && message.text.trim()) {
      preview = message.text.trim();
    } else if (message.imageUrl) {
      preview = "📷 Image";
    } else if (message.voiceUrl) {
      preview = "🎤 Voice Message";
    } else if (message.stickerUrl) {
      preview = "🎨 Sticker";
    } else {
      preview = "New message";
    }

    // Use the sender's profile for the notification title.
    const senderDoc = await db.collection("users").doc(senderId).get();
    const sender = senderDoc.data() || {};
    const senderName = sender.fullName || sender.handle || "New message";

    let sent = 0;
    let failed = 0;

    // FCM multicast supports up to 500 tokens per request.
    for (let i = 0; i < tokens.length; i += 500) {
      const batch = tokens.slice(i, i + 500);

      const result = await messaging.sendEachForMulticast({
        tokens: batch,
        notification: {
          title: senderName,
          body: preview.length > 180
            ? `${preview.substring(0, 177)}...`
            : preview,
        },
        data: {
          type: "user_chat",
          chatId: chatId,
          senderId: senderId,
        },
        android: {
          priority: "high",
          notification: {
            channelId: "high_importance_channel",
          },
        },
        apns: {
          headers: {
            "apns-priority": "10",
            "apns-push-type": "alert",
          },
          payload: {
            aps: {
              sound: "default",
            },
          },
        },
      });

      sent += result.successCount;
      failed += result.failureCount;

      result.responses.forEach((response, index) => {
        if (!response.success) {
          console.error(
            `Push failed for token ${i + index}:`,
            response.error?.code,
            response.error?.message
          );
        }
      });

      // Remove tokens that Firebase confirms are no longer valid.
      const cleanup = [];

      result.responses.forEach((response, index) => {
        const code = response.error?.code;

        if (
          code === "messaging/registration-token-not-registered" ||
          code === "messaging/invalid-registration-token"
        ) {
          cleanup.push(
            db.collection("users")
              .doc(recipientId)
              .collection("tokens")
              .doc(batch[index])
              .delete()
              .catch((error) => {
                console.error("Token cleanup failed:", error.message);
              })
          );
        }
      });

      await Promise.all(cleanup);
    }

    console.log(
      `Chat notification processed. Sent: ${sent}, failed: ${failed}`
    );

    return res.status(200).json({
      success: true,
      sent,
      failed,
    });
  } catch (error) {
    console.error("Notification request failed:", error.message);

    if (
      error.code === "auth/argument-error" ||
      error.code === "auth/invalid-id-token" ||
      error.code === "auth/id-token-expired" ||
      error.code === "auth/id-token-revoked"
    ) {
      return res.status(401).json({
        error: "Invalid or expired Firebase ID token.",
      });
    }

    return res.status(500).json({
      error: "Unable to process notification.",
    });
  }
});

// ==========================================
// PASSWORD-FREE ACCOUNT SWITCHING
// ==========================================

app.post("/switch-account", async (req, res) => {
  try {
    const { idToken } = req.body || {};

    if (
      typeof idToken !== "string" ||
      !idToken.trim()
    ) {
      return res.status(400).json({
        error: "A valid Firebase ID token is required.",
      });
    }

    // Verify the saved session is authentic and has not been revoked.
    const decoded = await admin.auth().verifyIdToken(idToken, true);

    // Derive the account identity from the verified token.
    // Never trust a UID sent separately in the request.
    const uid = decoded.uid;

    // Ensure the user still exists and is enabled.
    const user = await admin.auth().getUser(uid);

    if (user.disabled) {
      return res.status(403).json({
        error: "This account has been disabled.",
      });
    }

    // Generate a Firebase custom authentication token
    // for the verified account.
    const customToken = await admin.auth().createCustomToken(uid);

    console.log(`Account switching authorized for UID: ${uid}`);

    return res.status(200).json({
      success: true,
      customToken,
    });
  } catch (error) {
    console.error(
      "Account switch failed:",
      error.code || error.message
    );

    return res.status(401).json({
      error: "Session invalid or expired. Please log in again.",
    });
  }
});

// ==========================================
// START RENDER SERVER
// ==========================================

const PORT = process.env.PORT || 10000;

app.listen(PORT, "0.0.0.0", () => {
  console.log(`Wepree backend listening on port ${PORT}`);
});
