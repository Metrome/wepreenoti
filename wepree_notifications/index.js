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

// Public app-link verification. No profile data or Firebase credentials are exposed.
app.get('/.well-known/assetlinks.json', (req, res) => {
  const fingerprints = (process.env.ANDROID_SHA256_FINGERPRINTS || '')
    .split(',').map(s => s.trim().toUpperCase())
    .filter(s => /^(?:[0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(s));
  if (!fingerprints.length) return res.status(503).json({error: 'Android signing fingerprints not configured'});
  res.json([{relation: ['delegate_permission/common.handle_all_urls'], target: {
    namespace: 'android_app',
    package_name: process.env.ANDROID_PACKAGE_NAME || 'com.example.y_pree_beta_3',
    sha256_cert_fingerprints: [...new Set(fingerprints)]
  }}]);
});
app.get('/.well-known/apple-app-site-association', (req, res) => {
  res.json({applinks: {apps: [], details: [{
    appID: process.env.IOS_APP_ID || '95A6928CCY.com.example.yPreeBeta3',
    paths: ['/profile/*', '/group/*', '/post/*']
  }]}});
});
app.get(['/profile/:id', '/group/:id'], (req, res) => {
  res.set('Cache-Control', 'no-store');
  res.type('html').send(`<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><title>We Pree</title></head><body style="font-family:system-ui;text-align:center;padding:48px 20px;background:#fff5ef"><h1>We Pree</h1><h2>Shared profile</h2><p>Open this link on a device with We Pree installed and supported links enabled.</p><p>If you just installed the app, tap the original shared link again.</p></body></html>`);
});

app.get('/post/:collection/:id', (req, res) => {
  const { collection, id } = req.params;
  if (!['posts', 'loops', 'quotes'].includes(collection) ||
      !id || id.includes('/') || id === '.' || id === '..') {
    return res.status(404).send('Post not found');
  }
  res.set('Cache-Control', 'no-store');
  res.type('html').send(`<!doctype html><html><head>
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>We Pree - Shared Post</title></head>
    <body style="font-family:system-ui;text-align:center;padding:48px 20px;background:#fff5ef">
    <h1>We Pree</h1><h2>Someone shared a post with you</h2>
    <p>Open this link on a device with We Pree installed and supported links enabled.</p>
    <p>If you just installed the app, tap the original shared link again.</p>
    </body></html>`);
});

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

    if (message.sharedPost && typeof message.sharedPost === "object" && !Array.isArray(message.sharedPost)) {
      const collection = String(message.sharedPost.collection || message.sharedPost.postCollection || "").toLowerCase();
      const kind = collection === "loops" ? "loop" : collection === "quotes" ? "quote" : "post";
      preview = `🔗 Shared a ${kind} with you`;
    } else if (message.text && message.text.trim()) {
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
          type: message.sharedPost && typeof message.sharedPost === "object" ? "shared_post" : "user_chat",
          chatId: chatId,
          messageId: messageId,
          ...(message.sharedPost && typeof message.sharedPost === "object" ? {
            postId: String(message.sharedPost.originalPostId || message.sharedPost.postId || ""),
            collection: String(message.sharedPost.collection || message.sharedPost.postCollection || "posts"),
          } : {}),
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


// Read-only endpoint to verify the deployed group notification backend.
app.get('/notification-system-status', (req, res) => {
  res.status(200).json({
    status: 'ok',
    version: 'poll-group-context-v2',
    preferenceEndpoint: true,
    groupNotificationEndpoint: true,
    homeInbox: true,
  });
});

// ==========================================
// SAVE GROUP NOTIFICATION PREFERENCE
// ==========================================
app.post("/group-notification-preference", async (req, res) => {
  try {
    const authorization = req.headers.authorization || "";
    if (!authorization.startsWith("Bearer ")) {
      return res.status(401).json({error: "Firebase ID token required."});
    }
    const uid = (await admin.auth().verifyIdToken(authorization.slice(7))).uid;
    const {groupId, mode} = req.body || {};
    if (typeof groupId !== "string" || !groupId || groupId.length > 200 || groupId.includes("/") ||
        !["all", "important", "mute"].includes(mode)) {
      return res.status(400).json({error: "Invalid group or notification mode."});
    }

    const groupDoc = await db.collection("groups").doc(groupId).get();
    if (!groupDoc.exists || groupDoc.get("deleting") === true) {
      return res.status(404).json({error: "Group not found."});
    }
    const group = groupDoc.data() || {};
    const members = Array.isArray(group.members) ? group.members : [];
    const admins = Array.isArray(group.adminIds) ? group.adminIds : [];
    if (!members.includes(uid) && group.adminId !== uid && group.admin !== uid && !admins.includes(uid)) {
      return res.status(403).json({error: "Join the group before changing notifications."});
    }

    const userRef = db.collection("users").doc(uid);
    // Admin SDK uses field paths, so group IDs are always treated as literal keys.
    // The update is restricted to the authenticated user's own two preference fields.
    await userRef.update(
      new admin.firestore.FieldPath("groupNotificationPreferences", groupId), mode,
      new admin.firestore.FieldPath("groupNotifications", groupId), mode !== "mute"
    );
    return res.status(200).json({success: true, groupId, mode});
  } catch (error) {
    console.error("Group notification preference save failed:", error);
    if (["auth/argument-error", "auth/invalid-id-token", "auth/id-token-expired", "auth/id-token-revoked"].includes(error.code)) {
      return res.status(401).json({error: "Session expired. Sign in again."});
    }
    if (error.code === 5 || error.code === "not-found") {
      return res.status(404).json({error: "User profile does not exist."});
    }
    return res.status(500).json({error: "Unable to save notification preference."});
  }
});

// ==========================================
// GROUP NOTIFICATION PREFERENCES + DELIVERY
// ==========================================
// Firestore: users/{uid}.groupNotificationPreferences.{groupId}:
// "all" (default), "important", or "mute".
// Legacy users/{uid}.groupNotifications.{groupId}: false means muted.
function notificationMode(user, groupId) {
  const modes = user.groupNotificationPreferences || {};
  const mode = modes[groupId];
  if (["all", "important", "mute"].includes(mode)) return mode;
  const legacy = user.groupNotifications || {};
  return Object.prototype.hasOwnProperty.call(legacy, groupId) &&
    legacy[groupId] === false ? "mute" : "all";
}

function safeLabel(value, fallback = "Member") {
  const s = typeof value === "string" ? value.trim() : "";
  return s && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s) && s.length <= 80 ? s : fallback;
}

// A regular message is important when it is a reply to the recipient or
// explicitly mentions their @handle. New polls/posts are normal activity.
function importantForUser(event, recipientId, recipient) {
  if (event.kind !== "message") return false;
  const message = event.data;
  if (message.replyTo && message.replyTo.senderId === recipientId) return true;
  const handle = String(recipient.handle || "").replace(/^@/, "").toLowerCase();
  if (!handle) return false;
  const text = String(message.message || "").toLowerCase();
  const mentions = text.match(/@[a-z0-9_.]+/g) || [];
  return mentions.some((mention) => mention.slice(1) === handle);
}

async function userTokens(uid) {
  const snap = await db.collection("users").doc(uid).collection("tokens").get();
  const result = new Map();
  for (const doc of snap.docs) {
    const token = doc.get("token") || doc.get("Token") || doc.id;
    if (typeof token === "string" && token.length) result.set(token, doc.ref);
  }
  return result;
}

app.post("/send-group-notification", async (req, res) => {
  try {
    const authorization = req.headers.authorization || "";
    if (!authorization.startsWith("Bearer ")) {
      return res.status(401).json({error: "Firebase ID token required."});
    }
    const senderId = (await admin.auth().verifyIdToken(authorization.slice(7))).uid;
    const {groupId, messageId, collection, postId} = req.body || {};
    const validId = (s) => typeof s === "string" && s.length > 0 && s.length <= 200 && !s.includes("/");
    if (!validId(groupId)) return res.status(400).json({error: "Invalid groupId."});
    const isMessage = validId(messageId) && !postId && !collection;
    const isPost = !messageId && validId(postId) && ["posts", "loops", "quotes"].includes(collection);
    if (!isMessage && !isPost) {
      return res.status(400).json({error: "Provide messageId or collection and postId."});
    }
    const groupRef = db.collection("groups").doc(groupId);
    const groupSnap = await groupRef.get();
    if (!groupSnap.exists || groupSnap.get("deleting") === true) {
      return res.status(404).json({error: "Group not found."});
    }
    const group = groupSnap.data();
    const members = Array.isArray(group.members) ? [...new Set(group.members)] : [];
    if (!members.includes(senderId) && group.adminId !== senderId && group.admin !== senderId) {
      return res.status(403).json({error: "Sender is not a group member."});
    }
    const eventRef = isMessage
      ? groupRef.collection("messages").doc(messageId)
      : db.collection(collection).doc(postId);
    const snap = await eventRef.get();
    if (!snap.exists) return res.status(404).json({error: "Event not found."});
    const data = snap.data();
    if ((isMessage ? data.senderId : data.userId) !== senderId ||
        (isPost && data.groupId !== groupId)) {
      return res.status(403).json({error: "Caller does not own this group event."});
    }
    const eventTimestamp = data.timestamp;
    // Prevent triggering pushes for ancient events.
    if (!eventTimestamp || typeof eventTimestamp.toMillis !== "function" ||
        Math.abs(Date.now() - eventTimestamp.toMillis()) > 24 * 60 * 60 * 1000) {
      return res.status(400).json({error: "Event timestamp is missing or too old."});
    }
    const kind = isMessage ? "message" : "post";
    const type = isMessage ? String(data.type || "text") : collection;
    const event = {kind, type, data};
    // One notification dispatch per event, even if clients retry.
    const dispatchRef = groupRef.collection("notificationDispatches")
      .doc(isMessage ? `message_${messageId}` : `${collection}_${postId}`);
    // Record dispatch intent; per-recipient inbox creation below is idempotent.
    await dispatchRef.set({senderId, createdAt: admin.firestore.FieldValue.serverTimestamp()}, {merge: true});
    const name = safeLabel(group.groupName || "Group", "Group");
    const handle = String(group.groupHandle || "").trim().replace(/^@+/, "");
    const author = safeLabel(data.senderHandle || data.senderName || data.sender || "Member");
    const anonymous = String(group.type || "").toLowerCase() === "anonymous";
    let preview;
    if (!isMessage) preview = `New ${collection === "posts" ? "image post" : collection === "loops" ? "loop" : "quote"}`;
    else if (data.sharedPost && typeof data.sharedPost === "object" && !Array.isArray(data.sharedPost)) {
      const sharedCollection = String(data.sharedPost.collection || data.sharedPost.postCollection || "").toLowerCase();
      preview = `🔗 Shared a ${sharedCollection === "loops" ? "loop" : sharedCollection === "quotes" ? "quote" : "post"}`;
    }
    else if (type === "poll") preview = `📊 New poll: ${String(data.question || "Vote now").slice(0, 140)}`;
    else if (data.imageUrl) preview = "📷 Image";
    else if (data.voiceUrl) preview = "🎤 Voice message";
    else if (data.stickerUrl) preview = "Sticker";
    else preview = String(data.message || "New message").slice(0, 180);
    const body = anonymous ? preview : `${author}: ${preview}`;
    const groupContext = anonymous ? 'Anonymous group' : (handle ? `${name} (@${handle})` : name);
    const inboxMessage = `${groupContext} • ${body}`;
    let sent = 0, failed = 0, skipped = 0;
    const recipients = [...new Set([...members, group.adminId, group.admin].filter(Boolean))];
    for (const uid of recipients) {
      if (uid === senderId || !validId(uid)) continue;
      const userDoc = await db.collection("users").doc(uid).get();
      if (!userDoc.exists) continue;
      const recipient = userDoc.data() || {};
      const mode = notificationMode(recipient, groupId);
      if (mode === "mute" || (mode === "important" &&
        !importantForUser(event, uid, recipient))) { skipped++; continue; }
      // Persist the same filtered event for HomeScreen's bell inbox,
      // regardless of whether the device has an active FCM token.
      // A stable document ID prevents duplicate records on HTTP retries.
      const inboxId = isMessage
        ? `group_${groupId}_message_${messageId}`
        : `group_${groupId}_${collection}_${postId}`;
      const inboxRef = db.collection("users").doc(uid)
        .collection("notifications").doc(inboxId);
      try {
        await inboxRef.create({
          type: isMessage && type === "poll" ? "group_poll" : isPost ? "group_post" : "group_chat",
          groupId,
          groupName: anonymous ? 'Anonymous group' : name,
          groupHandle: anonymous ? '' : handle,
          ...(anonymous ? {} : {senderId}),
          senderHandle: anonymous ? '' : author,
          message: body,
          notificationText: inboxMessage,
          isRead: false,
          timestamp: admin.firestore.Timestamp.fromMillis(eventTimestamp.toMillis()),
          ...(isMessage ? {messageId} : {postId, collection}),
        });
      } catch (error) {
        // This user already received the event; never reset isRead to false.
        if (error.code === 6 || error.code === "already-exists") continue;
        throw error;
      }
      const tokenMap = await userTokens(uid);
      const tokens = [...tokenMap.keys()];
      for (let i = 0; i < tokens.length; i += 500) {
        const batch = tokens.slice(i, i + 500);
        const result = await messaging.sendEachForMulticast({
          tokens: batch,
          notification: {title: groupContext, body},
          data: {type: isMessage && type === "poll" ? "group_poll" : isPost ? "group_post" : "group_chat", groupId, groupName: anonymous ? 'Anonymous group' : name, groupHandle: anonymous ? '' : handle,
            title: groupContext, message: body,
            ...(isMessage ? {messageId} : {postId, collection})},
          android: {priority: "high", notification: {channelId: "high_importance_channel"}},
          apns: {headers: {"apns-priority": "10", "apns-push-type": "alert"},
            payload: {aps: {sound: "default"}}},
        });
        sent += result.successCount;
        failed += result.failureCount;
        const cleanup = [];
        result.responses.forEach((response, index) => {
          const code = response.error?.code;
          if (["messaging/registration-token-not-registered", "messaging/invalid-registration-token"].includes(code)) {
            const ref = tokenMap.get(batch[index]);
            if (ref) cleanup.push(ref.delete().catch((err) => console.error("Token cleanup:", err.message)));
          }
        });
        await Promise.all(cleanup);
      }
    }
    await dispatchRef.update({sent, failed, skipped, finishedAt: admin.firestore.FieldValue.serverTimestamp()});
    return res.status(200).json({success: true, sent, failed, skipped});
  } catch (error) {
    console.error("Group notification failed:", error);
    if (String(error.code || "").startsWith("auth/")) {
      return res.status(401).json({error: "Invalid or expired Firebase ID token."});
    }
    return res.status(500).json({error: "Unable to deliver group notifications."});
  }
});


// ==========================================
// POST / LOOP / QUOTE ENGAGEMENT NOTIFICATIONS
// ==========================================
// One push and Home inbox record per post per 30 minutes.
// This route verifies a real like or a recently created comment.
const POST_ENGAGEMENT_COOLDOWN_MS = 30 * 60 * 1000;
const validEngagementId = (value) => typeof value === "string" &&
  value.length > 0 && value.length <= 200 && !value.includes("/");

app.post("/notify-post-engagement", async (req, res) => {
  try {
    const authorization = req.headers.authorization || "";
    if (!authorization.startsWith("Bearer ")) {
      return res.status(401).json({error: "Firebase ID token required."});
    }
    const actorId = (await admin.auth()
      .verifyIdToken(authorization.slice(7))).uid;
    const {collection, postId, type, commentId} = req.body || {};
    if (!["posts", "loops", "quotes"].includes(collection) ||
        !validEngagementId(postId) || !["like", "comment"].includes(type)) {
      return res.status(400).json({error: "Invalid engagement request."});
    }

    const postRef = db.collection(collection).doc(postId);
    const postSnap = await postRef.get();
    if (!postSnap.exists) return res.status(404).json({error: "Post not found."});
    const post = postSnap.data() || {};
    const ownerId = post.userId || post.authorId || post.authorUid;
    if (!validEngagementId(ownerId)) return res.json({skipped: "no_owner"});
    if (ownerId === actorId) return res.json({skipped: "own_post"});

    if (type === "like") {
      if (!Array.isArray(post.likes) || !post.likes.includes(actorId)) {
        return res.status(403).json({error: "Like is not present."});
      }
    } else {
      if (!validEngagementId(commentId)) {
        return res.status(400).json({error: "commentId is required."});
      }
      const comment = await postRef.collection("comments").doc(commentId).get();
      if (!comment.exists) return res.status(404).json({error: "Comment not found."});
      const c = comment.data() || {};
      const author = c.userId || c.senderId || c.authorId || c.uid;
      if (author !== actorId) {
        return res.status(403).json({error: "Comment author mismatch."});
      }
      // Do not allow arbitrary replay of old comments.
      const stamp = c.timestamp || c.createdAt;
      if (!stamp || typeof stamp.toMillis !== "function" ||
          Math.abs(Date.now() - stamp.toMillis()) > 5 * 60 * 1000) {
        return res.status(400).json({error: "Comment is not recent."});
      }
    }

    const ownerRef = db.collection("users").doc(ownerId);
    const ownerSnap = await ownerRef.get();
    if (!ownerSnap.exists) return res.json({skipped: "owner_missing"});
    const owner = ownerSnap.data() || {};
    if (owner.engagementNotificationsEnabled === false) {
      return res.json({skipped: "disabled"});
    }
    const nowMs = Date.now();
    const cooldownRef = db.collection("engagementNotificationThrottle")
      .doc(`${collection}_${postId}`);
    const admitted = await db.runTransaction(async (tx) => {
      const snap = await tx.get(cooldownRef);
      const last = snap.exists ? snap.get("lastSentAt") : null;
      if (last && nowMs - last.toMillis() < POST_ENGAGEMENT_COOLDOWN_MS) {
        return false;
      }
      tx.set(cooldownRef, {
        ownerId, postId, collection, lastType: type,
        lastSentAt: admin.firestore.Timestamp.fromMillis(nowMs),
      });
      return true;
    });
    if (!admitted) return res.json({skipped: "cooldown"});

    const actorSnap = await db.collection("users").doc(actorId).get();
    const actor = actorSnap.data() || {};
    const rawHandle = String(actor.handle || "").replace(/^@+/, "").trim();
    const display = rawHandle ? `@${rawHandle}` : "Someone";
    const body = type === "like"
      ? `${display} liked your ${collection === "posts" ? "post" : collection === "loops" ? "loop" : "quote"}.`
      : `${display} commented on your ${collection === "posts" ? "post" : collection === "loops" ? "loop" : "quote"}.`;
    const eventTime = admin.firestore.Timestamp.fromMillis(nowMs);

    // Same inbox location and core fields as the existing group notifications.
    const inboxRef = ownerRef.collection("notifications")
      .doc(`engagement_${collection}_${postId}_${nowMs}`);
    await inboxRef.set({
      type: "post_engagement", postId, collection,
      engagementType: type, senderId: actorId, senderHandle: rawHandle,
      title: "WePree", message: body, notificationText: body,
      isRead: false, timestamp: eventTime,
    });

    const tokenMap = await userTokens(ownerId);
    const tokens = [...tokenMap.keys()];
    let sent = 0, failed = 0;
    for (let i = 0; i < tokens.length; i += 500) {
      const batch = tokens.slice(i, i + 500);
      const result = await messaging.sendEachForMulticast({
        tokens: batch,
        notification: {title: "WePree ❤️", body},
        data: {
          type: "post_engagement", collection, postId,
          engagementType: type,
        },
        android: {priority: "high", notification: {channelId: "high_importance_channel"}},
        apns: {
          headers: {"apns-priority": "10", "apns-push-type": "alert"},
          payload: {aps: {sound: "default"}},
        },
      });
      sent += result.successCount;
      failed += result.failureCount;
      const cleanup = [];
      result.responses.forEach((response, index) => {
        if (!response.success) {
          console.error(`Engagement push token ${i + index}:`,
            response.error?.code, response.error?.message);
        }
        const code = response.error?.code;
        if (["messaging/registration-token-not-registered",
          "messaging/invalid-registration-token"].includes(code)) {
          const ref = tokenMap.get(batch[index]);
          if (ref) cleanup.push(ref.delete().catch((err) =>
            console.error("Token cleanup failed:", err.message)));
        }
      });
      await Promise.all(cleanup);
    }
    console.log(`Engagement ${collection}/${postId}: ${sent} sent, ${failed} failed`);
    return res.json({success: true, sent, failed, inboxCreated: true});
  } catch (error) {
    console.error("Post engagement notification failed:", error);
    return res.status(500).json({error: "Unable to process engagement notification."});
  }
});


// ==========================================
// FOLLOW PUSH NOTIFICATIONS (30-minute cooldown per recipient)
// Existing clients can still create per-follow in-app inbox entries.
// This route only controls rate-limited FCM pushes.
// ==========================================
app.post("/notify-follow", async (req, res) => {
  try {
    const authorization = req.headers.authorization || "";
    if (!authorization.startsWith("Bearer ")) {
      return res.status(401).json({error: "Firebase ID token required."});
    }
    const followerId = (await admin.auth()
      .verifyIdToken(authorization.slice(7))).uid;
    const {followedId} = req.body || {};
    const valid = (s) => typeof s === "string" && s.length > 0 &&
      s.length <= 200 && !s.includes("/");
    if (!valid(followedId) || followedId === followerId) {
      return res.status(400).json({error: "Invalid followedId."});
    }

    // Never trust a client claim that someone was followed.
    const followRef = db.collection("follows")
      .doc(`${followerId}_${followedId}`);
    const followSnap = await followRef.get();
    if (!followSnap.exists ||
        followSnap.get("followerId") !== followerId ||
        followSnap.get("followingId") !== followedId) {
      return res.status(403).json({error: "Follow relationship not found."});
    }
    const createdAt = followSnap.get("createdAt");
    const now = Date.now();
    // Only newly-created follows trigger pushes. Prevents replays of old follows.
    if (!createdAt || typeof createdAt.toMillis !== "function" ||
        now - createdAt.toMillis() > 10 * 60 * 1000 ||
        createdAt.toMillis() > now + 60 * 1000) {
      return res.json({skipped: "not_a_new_follow"});
    }

    const followedRef = db.collection("users").doc(followedId);
    const [followedSnap, followerSnap] = await Promise.all([
      followedRef.get(), db.collection("users").doc(followerId).get(),
    ]);
    if (!followedSnap.exists) return res.json({skipped: "user_missing"});
    if (followedSnap.get("followNotificationsEnabled") === false) {
      return res.json({skipped: "disabled"});
    }
    const follower = followerSnap.data() || {};
    const rawHandle = String(follower.handle || "")
      .replace(/^@+/, "").trim();
    const label = rawHandle && !/\s/.test(rawHandle)
      ? `@${rawHandle}` : "Someone";

    // One push per followed user each 30 minutes, no matter how many follow.
    // The single Firestore transaction is safe across concurrent requests.
    const throttleRef = db.collection("followNotificationThrottle").doc(followedId);
    const admitted = await db.runTransaction(async (tx) => {
      const snap = await tx.get(throttleRef);
      const last = snap.exists ? snap.get("lastSentAt") : null;
      if (last && now - last.toMillis() < 30 * 60 * 1000) return false;
      tx.set(throttleRef, {
        lastSentAt: admin.firestore.Timestamp.fromMillis(now),
        lastFollowerId: followerId,
        lastFollowCreatedAt: createdAt,
      });
      return true;
    });
    if (!admitted) return res.json({skipped: "cooldown"});

    const tokenMap = await userTokens(followedId);
    const tokens = [...tokenMap.keys()];
    if (!tokens.length) return res.json({skipped: "no_tokens"});
    const body = `${label} started following you.`;
    let sent = 0, failed = 0;
    for (let i = 0; i < tokens.length; i += 500) {
      const batch = tokens.slice(i, i + 500);
      const result = await messaging.sendEachForMulticast({
        tokens: batch,
        notification: {title: "WePree", body},
        data: {type: "follow", senderId: followerId, followerId,
          recipientId: followedId},
        android: {priority: "high", notification: {
          channelId: "high_importance_channel"}},
        apns: {headers: {"apns-priority": "10", "apns-push-type": "alert"},
          payload: {aps: {sound: "default"}}},
      });
      sent += result.successCount;
      failed += result.failureCount;
      const cleanup = [];
      result.responses.forEach((response, index) => {
        if (!response.success) {
          console.error("Follow push token error:", response.error?.code,
            response.error?.message);
        }
        if (["messaging/registration-token-not-registered",
          "messaging/invalid-registration-token"].includes(response.error?.code)) {
          const ref = tokenMap.get(batch[index]);
          if (ref) cleanup.push(ref.delete().catch((err) =>
            console.error("Token cleanup failed:", err.message)));
        }
      });
      await Promise.all(cleanup);
    }
    console.log(`Follow for ${followedId}: ${sent} sent, ${failed} failed`);
    return res.json({success: true, sent, failed});
  } catch (error) {
    console.error("Follow notification failed:", error);
    return res.status(500).json({error: "Unable to send follow notification."});
  }
});


// ==========================================
// GROUP JOIN REQUEST + APPROVAL PUSH
// Firestore in-app notifications are created by GroupService.
// This endpoint sends FCM only (no duplicate inbox entries).
// ==========================================
app.post('/notify-group-join', async (req, res) => {
  try {
    const authorization = req.headers.authorization || '';
    if (!authorization.startsWith('Bearer ')) {
      return res.status(401).json({error: 'Firebase ID token required.'});
    }
    const actorId = (await admin.auth().verifyIdToken(
      authorization.slice(7))).uid;

    const {groupId, requesterId, event} = req.body || {};
    const validId = (value) => typeof value === 'string' &&
      value.length > 0 && value.length <= 200 && !value.includes('/');
    if (!validId(groupId) || !validId(requesterId) ||
        !['requested', 'approved'].includes(event)) {
      return res.status(400).json({error: 'Invalid group join event.'});
    }

    const groupRef = db.collection('groups').doc(groupId);
    const [groupSnap, requestSnap] = await Promise.all([
      groupRef.get(),
      groupRef.collection('joinRequests').doc(requesterId).get(),
    ]);
    if (!groupSnap.exists || !requestSnap.exists ||
        groupSnap.get('deleting') === true) {
      return res.status(404).json({error: 'Group or request missing.'});
    }

    const group = groupSnap.data();
    const request = requestSnap.data();
    const adminId = String(group.adminId || group.admin || '');
    const status = event === 'requested' ? 'pending' : 'approved';
    if (!adminId || request.status !== status ||
        (request.uid && request.uid !== requesterId)) {
      return res.status(403).json({error: 'Request is not in required state.'});
    }
    if (event === 'requested' && actorId !== requesterId) {
      return res.status(403).json({error: 'Only requester can send request push.'});
    }
    if (event === 'approved' && actorId !== adminId) {
      return res.status(403).json({error: 'Only admin can send approval push.'});
    }
    if (event === 'approved' &&
        !(Array.isArray(group.members) && group.members.includes(requesterId))) {
      return res.status(403).json({error: 'Requester is not yet a member.'});
    }

    // Reject old requests and delayed replays. Each request generation
    // gets one push for requested and one for approved.
    const eventStamp = event === 'requested'
      ? request.timestamp : request.processedAt;
    if (!eventStamp || typeof eventStamp.toMillis !== 'function') {
      return res.json({skipped: 'missing_event_timestamp'});
    }
    const age = Date.now() - eventStamp.toMillis();
    if (age < -60 * 1000 || age > 10 * 60 * 1000) {
      return res.json({skipped: 'stale_event'});
    }

    const recipientId = event === 'requested' ? adminId : requesterId;
    if (recipientId === actorId) return res.json({skipped: 'own_event'});
    const recipientSnap = await db.collection('users').doc(recipientId).get();
    if (!recipientSnap.exists) return res.json({skipped: 'missing_recipient'});
    if (recipientSnap.get('groupJoinNotificationsEnabled') === false) {
      return res.json({skipped: 'disabled'});
    }

    // Atomic claim handles duplicate requests/retries and concurrent devices.
    const claimId = `${event}_${groupId}_${requesterId}` +
      `_${eventStamp.seconds}_${eventStamp.nanoseconds}`;
    const claimRef = db.collection('groupJoinPushClaims').doc(claimId);
    const admitted = await db.runTransaction(async (tx) => {
      const existing = await tx.get(claimRef);
      if (existing.exists) return false;
      tx.create(claimRef, {
        groupId, requesterId, recipientId, event,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return true;
    });
    if (!admitted) return res.json({skipped: 'already_processed'});

    const groupName = String(group.groupName || 'your group');
    const requesterHandle = String(request.requesterHandle || '')
      .replace(/^@+/, '').trim();
    const anonymous = String(group.type || '').trim().toLowerCase() === 'anonymous';
    const requesterLabel = anonymous ? 'Someone' : (requesterHandle
      ? `@${requesterHandle}` : String(request.requesterName || 'Someone'));
    const title = event === 'requested'
      ? 'New group join request' : 'Your join request was approved!';
    const body = event === 'requested'
      ? `${requesterLabel} wants to join ${groupName}.`
      : `You can now join ${groupName} on WePree.`;

    const tokenMap = await userTokens(recipientId);
    const tokens = [...tokenMap.keys()];
    if (!tokens.length) return res.json({skipped: 'no_tokens'});
    let sent = 0, failed = 0;
    for (let i = 0; i < tokens.length; i += 500) {
      const batch = tokens.slice(i, i + 500);
      const result = await messaging.sendEachForMulticast({
        tokens: batch,
        notification: {title, body},
        data: {
          type: event === 'requested' ? 'join_request' : 'join_request_approved',
          groupId,
          ...(anonymous ? {groupType: 'anonymous', groupName, message: body} : {requesterId, senderId: actorId}),
          source: 'notification_panel',
        },
        android: {priority: 'high', notification: {
          channelId: 'high_importance_channel',
        }},
        apns: {
          headers: {'apns-priority': '10', 'apns-push-type': 'alert'},
          payload: {aps: {sound: 'default'}},
        },
      });
      sent += result.successCount;
      failed += result.failureCount;
      const cleanup = [];
      result.responses.forEach((response, index) => {
        if (!response.success) {
          console.error('Group join push failed:', response.error?.code,
            response.error?.message);
        }
        if (['messaging/registration-token-not-registered',
          'messaging/invalid-registration-token'].includes(response.error?.code)) {
          const ref = tokenMap.get(batch[index]);
          if (ref) cleanup.push(ref.delete().catch(console.error));
        }
      });
      await Promise.all(cleanup);
    }
    console.log(`Group join ${event} for ${groupId}: ` +
      `${sent} sent, ${failed} failed`);
    return res.json({success: true, sent, failed});
  } catch (error) {
    console.error('Group join push error:', error);
    return res.status(500).json({error: 'Unable to send group join push.'});
  }
});


// ==========================================
// POLL RESULT NOTIFICATIONS TO PARTICIPANTS
// ==========================================
// Reuses the existing group membership, userTokens, and notificationMode helpers.
app.post('/notify-poll-result', async (req, res) => {
  try {
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      return res.status(401).json({error: 'Firebase ID token required.'});
    }
    const actorId = (await admin.auth().verifyIdToken(authHeader.slice(7))).uid;
    const {groupId, pollId} = req.body || {};
    const valid = value => typeof value === 'string' && value.length > 0 &&
      value.length <= 200 && !value.includes('/');
    if (!valid(groupId) || !valid(pollId)) {
      return res.status(400).json({error: 'Invalid groupId or pollId.'});
    }
    const groupRef = db.collection('groups').doc(groupId);
    const [groupSnap, pollSnap] = await Promise.all([
      groupRef.get(), groupRef.collection('messages').doc(pollId).get(),
    ]);
    if (!groupSnap.exists || !pollSnap.exists || pollSnap.get('type') !== 'poll') {
      return res.status(404).json({error: 'Poll not found.'});
    }
    const group = groupSnap.data() || {};
    const poll = pollSnap.data() || {};
    const votes = poll.votes && typeof poll.votes === 'object' &&
      !Array.isArray(poll.votes) ? poll.votes : {};
    const voters = Object.keys(votes).filter(valid);
    const admins = [group.adminId, group.admin, ...(group.adminIds || [])];
    // A participant or group admin may ask to dispatch a finalized result.
    if (!voters.includes(actorId) && !admins.includes(actorId)) {
      return res.status(403).json({error: 'Not authorized for this poll.'});
    }
    const status = String(poll.status || '').toLowerCase();
    // Never announce a result while voting is open or the admin has a tie to resolve.
    const approved = poll.uploaded === true || status === 'approved';
    const denied = poll.uploaded === 'denied' ||
      ['denied', 'rejected'].includes(status);
    if (!approved && !denied) {
      return res.json({skipped: 'poll_not_final'});
    }
    const yes = Object.values(votes).filter(v => v === 'yes').length;
    const no = Object.values(votes).filter(v => v === 'no').length;
    const groupName = safeLabel(group.groupName || 'Your group', 'Your group');
    const title = `Poll result • ${groupName}`;
    const body = approved
      ? `Voting finished: ${yes} Yes, ${no} No. The post was approved.`
      : `Voting finished: ${yes} Yes, ${no} No. The post was not approved.`;
    let sent = 0, failed = 0, skipped = 0;
    for (const uid of voters) {
      const userRef = db.collection('users').doc(uid);
      const userSnap = await userRef.get();
      if (!userSnap.exists) continue;
      const mode = notificationMode(userSnap.data() || {}, groupId);
      if (mode === 'mute') { skipped++; continue; }
      // Idempotent inbox document: HTTP retries cannot notify the same voter twice.
      const inboxRef = userRef.collection('notifications')
        .doc(`poll_result_${groupId}_${pollId}`);
      try {
        await inboxRef.create({
          type: 'group_poll_result', groupId, groupName, pollId,
          message: body, result: approved ? 'approved' : 'denied',
          yesVotes: yes, noVotes: no, isRead: false,
          timestamp: admin.firestore.FieldValue.serverTimestamp(),
        });
      } catch (error) {
        if (error.code === 6 || error.code === 'already-exists') {
          skipped++; continue;
        }
        throw error;
      }
      const tokenMap = await userTokens(uid);
      const tokens = [...tokenMap.keys()];
      for (let i = 0; i < tokens.length; i += 500) {
        const batch = tokens.slice(i, i + 500);
        const result = await messaging.sendEachForMulticast({
          tokens: batch,
          notification: {title, body},
          data: {type: 'group_poll_result', groupId, pollId,
            groupName, result: approved ? 'approved' : 'denied',
            title, message: body},
          android: {priority: 'high', notification: {
            channelId: 'high_importance_channel'}},
          apns: {payload: {aps: {sound: 'default'}}},
        });
        sent += result.successCount;
        failed += result.failureCount;
        await Promise.all(result.responses.map((response, j) => {
          if (!['messaging/registration-token-not-registered',
                 'messaging/invalid-registration-token']
                 .includes(response.error?.code)) return Promise.resolve();
          const ref = tokenMap.get(batch[j]);
          return ref ? ref.delete().catch(console.error) : Promise.resolve();
        }));
      }
    }
    console.log(`Poll result ${groupId}/${pollId}: ${sent} sent, ${failed} failed, ${skipped} skipped`);
    return res.json({success: true, sent, failed, skipped});
  } catch (error) {
    console.error('Poll result notification failed:', error);
    return res.status(500).json({error: 'Poll result notification failed.'});
  }
});

// ==========================================
// POLL TIE: ADMIN ACTION REQUIRED
// ==========================================
// Call after the poll's finalizer sets status="awaiting_admin".
// Idempotent: one inbox notification and one push attempt per poll.
app.post('/notify-poll-tie', async (req, res) => {
  try {
    const authorization = req.headers.authorization || '';
    if (!authorization.startsWith('Bearer ')) {
      return res.status(401).json({error: 'Firebase ID token required.'});
    }
    const actorId = (await admin.auth().verifyIdToken(authorization.slice(7))).uid;
    const {groupId, pollId} = req.body || {};
    const valid = v => typeof v === 'string' && v.length > 0 &&
      v.length <= 200 && !v.includes('/');
    if (!valid(groupId) || !valid(pollId)) {
      return res.status(400).json({error: 'Invalid groupId or pollId.'});
    }
    const groupRef = db.collection('groups').doc(groupId);
    const pollRef = groupRef.collection('messages').doc(pollId);
    const [groupSnap, pollSnap] = await Promise.all([groupRef.get(), pollRef.get()]);
    if (!groupSnap.exists || !pollSnap.exists || pollSnap.get('type') !== 'poll') {
      return res.status(404).json({error: 'Group poll not found.'});
    }
    const group = groupSnap.data() || {};
    const poll = pollSnap.data() || {};
    const members = Array.isArray(group.members) ? group.members : [];
    const admins = [...new Set([group.adminId, group.admin,
      ...(Array.isArray(group.adminIds) ? group.adminIds : []),
      ...(Array.isArray(group.admins) ? group.admins : [])].filter(valid))];
    if (!members.includes(actorId) && !admins.includes(actorId)) {
      return res.status(403).json({error: 'Only group members may report a tie.'});
    }
    if (poll.status !== 'awaiting_admin' || poll.uploaded !== false) {
      return res.json({skipped: 'poll_not_awaiting_admin'});
    }
    const votes = poll.votes && typeof poll.votes === 'object' &&
      !Array.isArray(poll.votes) ? Object.values(poll.votes) : [];
    const yes = votes.filter(v => v === 'yes').length;
    const no = votes.filter(v => v === 'no').length;
    if (yes !== no) return res.json({skipped: 'not_tied'});
    const groupName = safeLabel(group.groupName || 'your group', 'your group');
    const title = `Tie vote in ${groupName}`;
    const body = `The poll ended ${yes}-${no}. Open WePree to approve or reject the post.`;
    let sent = 0, failed = 0, skipped = 0;
    for (const adminId of admins) {
      if (!valid(adminId)) continue;
      const inboxRef = db.collection('users').doc(adminId)
        .collection('notifications').doc(`poll_tie_${groupId}_${pollId}`);
      try {
        await inboxRef.create({
          type: 'poll_tie_admin', groupId, groupName, pollId,
          message: body, title, status: 'pending',
          yesVotes: yes, noVotes: no, isRead: false,
          timestamp: admin.firestore.FieldValue.serverTimestamp(),
        });
      } catch (error) {
        if (error.code === 6 || error.code === 'already-exists') {
          skipped++; continue;
        }
        throw error;
      }
      const tokenMap = await userTokens(adminId);
      const tokens = [...tokenMap.keys()];
      for (let i = 0; i < tokens.length; i += 500) {
        const batch = tokens.slice(i, i + 500);
        const response = await messaging.sendEachForMulticast({
          tokens: batch,
          notification: {title, body},
          data: {type: 'poll_tie_admin', groupId, groupName,
            pollId, title, message: body, source: 'notification_panel'},
          android: {priority: 'high', notification: {
            channelId: 'high_importance_channel'}},
          apns: {payload: {aps: {sound: 'default'}}},
        });
        sent += response.successCount;
        failed += response.failureCount;
        await Promise.all(response.responses.map((result, j) => {
          if (!['messaging/registration-token-not-registered',
                 'messaging/invalid-registration-token']
                 .includes(result.error?.code)) return Promise.resolve();
          const tokenRef = tokenMap.get(batch[j]);
          return tokenRef ? tokenRef.delete().catch(console.error) : Promise.resolve();
        }));
      }
    }
    console.log(`Tie alert ${groupId}/${pollId}: ${sent} sent, ${failed} failed, ${skipped} duplicates`);
    return res.json({success: true, sent, failed, skipped});
  } catch (error) {
    console.error('Poll tie notification failed:', error);
    return res.status(500).json({error: 'Poll tie notification failed.'});
  }
});

// ==========================================
// START RENDER SERVER
// ==========================================

const PORT = process.env.PORT || 10000;


// ================================================
// NEW GROUP MEMBER: 30-minute cooldown per recipient per group
// ================================================
// Public joins are initiated by the joining member. Approved private
// joins can be initiated by the admin after their approval batch commits.
// A stable event claim also prevents duplicate alerts on retries.
app.post('/notify-group-member-joined', async (req, res) => {
  try {
    const authorization = req.headers.authorization || '';
    if (!authorization.startsWith('Bearer ')) {
      return res.status(401).json({error: 'Firebase ID token required.'});
    }
    const actorId = (await admin.auth().verifyIdToken(authorization.slice(7))).uid;
    const {groupId, memberId} = req.body || {};
    const validId = (s) => typeof s === 'string' && s.length > 0 &&
      s.length <= 200 && !s.includes('/');
    if (!validId(groupId) || !validId(memberId)) {
      return res.status(400).json({error: 'Invalid group/member ID.'});
    }
    const groupRef = db.collection('groups').doc(groupId);
    const groupSnap = await groupRef.get();
    if (!groupSnap.exists || groupSnap.get('deleting') === true) {
      return res.status(404).json({error: 'Group not found.'});
    }
    const group = groupSnap.data() || {};
    const members = [...new Set(Array.isArray(group.members) ? group.members : [])];
    const adminIds = [...new Set([group.adminId, group.admin,
      ...(Array.isArray(group.adminIds) ? group.adminIds : []),
      ...(Array.isArray(group.admins) ? group.admins : [])].filter(Boolean))];
    const isAdmin = adminIds.includes(actorId);
    if (!members.includes(memberId) || (actorId !== memberId && !isAdmin)) {
      return res.status(403).json({error: 'Membership verification failed.'});
    }
    // Only allow admin-submitted joins where approval was recently recorded.
    if (actorId !== memberId) {
      const requestSnap = await groupRef.collection('joinRequests').doc(memberId).get();
      const stamp = requestSnap.get('processedAt');
      if (!requestSnap.exists || requestSnap.get('status') !== 'approved' ||
        !stamp || typeof stamp.toMillis !== 'function' ||
        Date.now() - stamp.toMillis() > 10 * 60 * 1000) {
        return res.status(403).json({error: 'No recent approved join request.'});
      }
    }
    // Only one member-joined event per group+member. For a rejoin,
    // an additional event generation ID would be required.
    const eventRef = groupRef.collection('memberJoinPushEvents').doc(memberId);
    const accepted = await db.runTransaction(async (tx) => {
      const event = await tx.get(eventRef);
      if (event.exists) return false;
      tx.create(eventRef, {memberId, actorId,
        createdAt: admin.firestore.FieldValue.serverTimestamp()});
      return true;
    });
    if (!accepted) return res.json({skipped: 'already_processed'});

    const groupName = String(group.groupName || 'your group').slice(0, 100);
    const anonymous = String(group.type || '').toLowerCase() === 'anonymous';
    const memberSnap = await db.collection('users').doc(memberId).get();
    const member = memberSnap.data() || {};
    const handle = String(member.handle || '').replace(/^@+/, '').trim();
    const name = String(member.fullName || 'Someone').slice(0, 80);
    if (anonymous) return res.status(200).json({success: true, skipped: 'anonymous_member_privacy'});
    const memberLabel = anonymous ? 'A new member' : (handle ? `@${handle}` : name);
    const title = `New member in ${groupName}`;
    const body = `${memberLabel} joined ${groupName}.`;
    let sent = 0, failed = 0, suppressed = 0;
    const now = admin.firestore.Timestamp.now();
    const recipients = [...new Set([...members, ...adminIds])];
    for (const uid of recipients) {
      if (!validId(uid) || uid === memberId) continue;
      const userSnap = await db.collection('users').doc(uid).get();
      if (!userSnap.exists) continue;
      const mode = notificationMode(userSnap.data() || {}, groupId);
      if (mode !== 'all') { suppressed++; continue; }
      const throttleRef = db.collection('groupMemberJoinThrottles')
        .doc(`${groupId}_${uid}`);
      // 30 minute cooldown *per recipient*, across every member join.
      const eligible = await db.runTransaction(async (tx) => {
        const snap = await tx.get(throttleRef);
        const previous = snap.get('lastSentAt');
        if (previous && typeof previous.toMillis === 'function' &&
          now.toMillis() - previous.toMillis() < 30 * 60 * 1000) return false;
        tx.set(throttleRef, {groupId, recipientId: uid, lastSentAt: now});
        return true;
      });
      if (!eligible) { suppressed++; continue; }
      const inboxRef = db.collection('users').doc(uid).collection('notifications')
        .doc(`group_member_join_${groupId}_${memberId}`);
      await inboxRef.set({type: 'group_member_join', groupId,
        groupName, senderId: memberId, message: body, notificationText: body,
        isRead: false, timestamp: now});
      const tokenMap = await userTokens(uid);
      const tokens = [...tokenMap.keys()];
      for (let i = 0; i < tokens.length; i += 500) {
        const batch = tokens.slice(i, i + 500);
        const response = await messaging.sendEachForMulticast({
          tokens: batch, notification: {title, body},
          data: {type: 'group_member_join', groupId, groupName,
            source: 'notification_panel', message: body},
          android: {priority: 'high', notification: {channelId: 'high_importance_channel'}},
          apns: {headers: {'apns-priority': '10', 'apns-push-type': 'alert'},
            payload: {aps: {sound: 'default'}}},
        });
        sent += response.successCount;
        failed += response.failureCount;
        const cleanup = [];
        response.responses.forEach((r, index) => {
          if (['messaging/registration-token-not-registered',
            'messaging/invalid-registration-token'].includes(r.error?.code)) {
            const ref = tokenMap.get(batch[index]);
            if (ref) cleanup.push(ref.delete().catch(console.error));
          }
        });
        await Promise.all(cleanup);
      }
    }
    return res.json({success: true, sent, failed, suppressed});
  } catch (error) {
    console.error('Group member joined push failed:', error);
    return res.status(500).json({error: 'Unable to notify group members.'});
  }
});


// ==========================================
// NEW STORY ALERTS FOR FOLLOWERS
// ==========================================
// This endpoint does not accept recipient IDs from the client.
// It checks the newly created story and follows/{followerId}_{authorId}.
// A one-hour per-followed-author cooldown avoids alerts for every story.
app.post("/notify-story-posted", async (req, res) => {
  try {
    const authorization = req.headers.authorization || "";
    if (!authorization.startsWith("Bearer ")) {
      return res.status(401).json({error: "Firebase ID token required."});
    }
    const authorId = (await admin.auth().verifyIdToken(authorization.slice(7))).uid;
    const storyId = req.body?.storyId;
    if (typeof storyId !== "string" || !storyId || storyId.includes("/") || storyId.length > 200) {
      return res.status(400).json({error: "Invalid storyId."});
    }
    const storyDoc = await db.collection("stories").doc(storyId).get();
    if (!storyDoc.exists || storyDoc.get("uid") !== authorId) {
      return res.status(403).json({error: "Story does not belong to the caller."});
    }
    const createdAt = storyDoc.get("timestamp");
    const expiresAt = storyDoc.get("expiresAt");
    const now = Date.now();
    if (!createdAt?.toMillis || Math.abs(now - createdAt.toMillis()) > 10 * 60 * 1000 ||
        (expiresAt?.toMillis && expiresAt.toMillis() <= now)) {
      return res.status(400).json({error: "Story is expired or not recent."});
    }

    const authorDoc = await db.collection("users").doc(authorId).get();
    const authorData = authorDoc.data() || {};
    const handle = String(authorData.handle || "").trim().replace(/^@/, "");
    const name = safeLabel(handle ? `@${handle}` : authorData.fullName, "Someone you follow");
    const title = `${name} posted a story`;
    const body = "Tap to see their new story on WePree.";
    let notified = 0, suppressed = 0, sent = 0, failed = 0;

    // Paginate to avoid only notifying the first query page for popular accounts.
    let lastDoc = null;
    while (true) {
      let q = db.collection("follows").where("followingId", "==", authorId)
        .orderBy(admin.firestore.FieldPath.documentId()).limit(200);
      if (lastDoc) q = q.startAfter(lastDoc);
      const page = await q.get();
      if (page.empty) break;
      lastDoc = page.docs[page.docs.length - 1];
      for (const followDoc of page.docs) {
        const followerId = followDoc.get("followerId");
        if (typeof followerId !== "string" || !followerId || followerId.includes("/") || followerId === authorId) continue;
        const recipientRef = db.collection("users").doc(followerId);
        const recipientSnap = await recipientRef.get();
        if (!recipientSnap.exists || recipientSnap.get("storyNotificationsEnabled") === false) continue;
        const throttleRef = recipientRef.collection("notificationCooldowns").doc(`story_${authorId}`);
        const notificationRef = recipientRef.collection("notifications").doc(`story_${storyId}`);
        const allowed = await db.runTransaction(async (tx) => {
          const [throttle, inbox] = await Promise.all([tx.get(throttleRef), tx.get(notificationRef)]);
          if (inbox.exists) return false;
          const previous = throttle.get("lastNotifiedAt");
          if (previous?.toMillis && now - previous.toMillis() < 60 * 60 * 1000) return false;
          tx.set(throttleRef, {lastNotifiedAt: admin.firestore.Timestamp.fromMillis(now), storyId});
          tx.create(notificationRef, {
            type: "story_posted", storyId, senderId: authorId, senderName: name,
            message: `${name} posted a new story.`, isRead: false,
            timestamp: admin.firestore.Timestamp.fromMillis(now),
          });
          return true;
        });
        if (!allowed) { suppressed++; continue; }
        notified++;
        const tokenMap = await userTokens(followerId);
        const tokens = [...tokenMap.keys()];
        for (let i = 0; i < tokens.length; i += 500) {
          const batch = tokens.slice(i, i + 500);
          const result = await messaging.sendEachForMulticast({
            tokens: batch,
            notification: {title, body},
            data: {type: "story_posted", source: "notification_panel", storyId, senderId: authorId, title, message: body},
            android: {priority: "high", notification: {channelId: "high_importance_channel"}},
            apns: {headers: {"apns-priority": "10", "apns-push-type": "alert"}, payload: {aps: {sound: "default"}}},
          });
          sent += result.successCount;
          failed += result.failureCount;
          const cleanup = [];
          result.responses.forEach((r, index) => {
            if (["messaging/registration-token-not-registered", "messaging/invalid-registration-token"].includes(r.error?.code)) {
              const ref = tokenMap.get(batch[index]);
              if (ref) cleanup.push(ref.delete().catch((e) => console.error("Invalid token cleanup", e.message)));
            }
          });
          await Promise.all(cleanup);
        }
      }
      if (page.size < 200) break;
    }
    return res.json({success: true, notified, suppressed, sent, failed});
  } catch (error) {
    console.error("Story push failed:", error);
    return res.status(500).json({error: "Unable to notify followers of story."});
  }
});


// ==========================================
// NOTIFY WHEN A MESSAGE RECEIVES A REACTION
// ==========================================
app.post('/notify-message-reaction', async (req, res) => {
  try {
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      return res.status(401).json({error: 'Firebase ID token required.'});
    }
    const actorId = (await admin.auth().verifyIdToken(authHeader.slice(7))).uid;
    const {kind, roomId, messageId, emoji} = req.body || {};
    const validId = (value) => typeof value === 'string' &&
      value.length > 0 && value.length <= 200 && !value.includes('/');
    if (!['private', 'group'].includes(kind) || !validId(roomId) ||
        !validId(messageId) || !['👍', '❤️', '😂', '😮', '😢', '🔥'].includes(emoji)) {
      return res.status(400).json({error: 'Invalid reaction event.'});
    }

    const roomRef = db.collection(kind === 'private' ? 'chats' : 'groups').doc(roomId);
    const roomSnap = await roomRef.get();
    if (!roomSnap.exists) return res.status(404).json({error: 'Conversation not found.'});
    const room = roomSnap.data() || {};
    const allowed = kind === 'private'
      ? Array.isArray(room.users) && room.users.includes(actorId)
      : [room.adminId, room.admin, ...(room.adminIds || []), ...(room.admins || []),
          ...(room.members || [])].includes(actorId) &&
          !(room.bannedMembers || []).includes(actorId);
    if (!allowed) return res.status(403).json({error: 'Not a conversation participant.'});

    const msgRef = roomRef.collection('messages').doc(messageId);
    const msgSnap = await msgRef.get();
    if (!msgSnap.exists) return res.status(404).json({error: 'Message not found.'});
    const message = msgSnap.data() || {};
    const authorId = message.senderId;
    if (!validId(authorId) || authorId === actorId) {
      return res.json({success: true, skipped: 'own_or_missing_author'});
    }
    if (kind === 'private' && !(room.users || []).includes(authorId)) {
      return res.status(403).json({error: 'Invalid message author.'});
    }
    if (message.reactions?.[actorId] !== emoji) {
      return res.status(409).json({error: 'Reaction is no longer current.'});
    }
    const event = message.reactionEvents?.[actorId];
    if (!event || event.emoji !== emoji || !event.at ||
        typeof event.at.toMillis !== 'function') {
      return res.status(409).json({error: 'Missing reaction event marker.'});
    }
    const age = Date.now() - event.at.toMillis();
    if (age < -30000 || age > 5 * 60 * 1000) {
      return res.status(409).json({error: 'Reaction event expired.'});
    }

    // One event per actor/message in a short window; no spamming the author
    // when the actor repeatedly cycles between different emoji.
    const throttleRef = db.collection('reactionPushThrottle')
      .doc(`${kind}_${roomId}_${messageId}_${actorId}`);
    const recipientRef = db.collection('users').doc(authorId);
    const inboxRef = recipientRef.collection('notifications')
      .doc(`reaction_${kind}_${roomId}_${messageId}_${actorId}_${event.at.toMillis()}`);
    const actorSnap = await db.collection('users').doc(actorId).get();
    const actor = actorSnap.data() || {};
    const anonymous = kind === 'group' && room.type === 'anonymous';
    const actorName = anonymous ? 'A group member' :
      (actor.handle ? `@${String(actor.handle).replace(/^@/, '')}` : actor.fullName || 'Someone');
    const body = `${actorName} reacted ${emoji} to your message${kind === 'group' ? ` in ${anonymous ? 'an anonymous group' : (room.name || room.groupName || 'your group')}` : ''}.`;
    const now = admin.firestore.Timestamp.now();
    const claim = await db.runTransaction(async (tx) => {
      const [oldThrottle, oldInbox] = await Promise.all([
        tx.get(throttleRef), tx.get(inboxRef),
      ]);
      if (oldInbox.exists) return false;
      const last = oldThrottle.get('lastSentAt');
      if (last && now.toMillis() - last.toMillis() < 60000) return false;
      tx.set(throttleRef, {lastSentAt: now, authorId, emoji}, {merge: true});
      tx.create(inboxRef, {
        type: 'message_reaction', kind, chatId: kind === 'private' ? roomId : '',
        groupId: kind === 'group' ? roomId : '', messageId,
        ...(anonymous ? {} : {senderId: actorId}), senderName: actorName, emoji,
        message: body, isRead: false, timestamp: now,
      });
      return true;
    });
    if (!claim) return res.json({success: true, suppressed: true});

    const tokenMap = await userTokens(authorId);
    const tokens = [...tokenMap.keys()];
    let sent = 0; let failed = 0;
    for (let i = 0; i < tokens.length; i += 500) {
      const batch = tokens.slice(i, i + 500);
      const response = await messaging.sendEachForMulticast({
        tokens: batch,
        notification: {title: 'New message reaction', body},
        data: {type: 'message_reaction', source: 'notification_panel',
          kind, roomId, messageId, ...(anonymous ? {} : {senderId: actorId}),
          ...(kind === 'private' ? {chatId: roomId} : {groupId: roomId})},
        android: {priority: 'high', notification: {channelId: 'high_importance_channel'}},
        apns: {headers: {'apns-priority': '10', 'apns-push-type': 'alert'},
          payload: {aps: {sound: 'default'}}},
      });
      sent += response.successCount;
      failed += response.failureCount;
      const cleanup = [];
      response.responses.forEach((entry, j) => {
        if (['messaging/registration-token-not-registered',
          'messaging/invalid-registration-token'].includes(entry.error?.code)) {
          const ref = tokenMap.get(batch[j]);
          if (ref) cleanup.push(ref.delete().catch(console.error));
        }
      });
      await Promise.all(cleanup);
    }
    return res.json({success: true, sent, failed});
  } catch (error) {
    console.error('Reaction notification failed:', error);
    if (String(error.code || '').startsWith('auth/')) {
      return res.status(401).json({error: 'Invalid Firebase token.'});
    }
    return res.status(500).json({error: 'Failed to send reaction notification.'});
  }
});

// Developer recommendations. All privileged operations require Firebase Auth,
// an allowlisted developer UID and the shared server-side passcode.
const featureCrypto = require('crypto');
const featureCollections = ['posts', 'loops', 'quotes'];
const featureAttempts = new Map();
const featureIdOK = id => typeof id === 'string' && /^[A-Za-z0-9_-]{1,200}$/.test(id);
async function featureAuth(req, res, next) {
  try {
    const header = req.headers.authorization || '';
    if (!header.startsWith('Bearer ')) return res.status(401).json({error:'Sign in first.'});
    req.featureUid = (await admin.auth().verifyIdToken(header.slice(7), true)).uid;
    next();
  } catch (_) { return res.status(401).json({error:'Invalid session.'}); }
}
function featureAdmin(req, res, next) {
  const allowed = (process.env.FEATURE_ADMIN_UIDS || '').split(',').map(x => x.trim());
  const secret = process.env.FEATURE_ADMIN_PASSCODE || '';
  if (!secret || !allowed.includes(req.featureUid)) return res.status(403).json({error:'Developer access unavailable.'});
  const now = Date.now();
  for (const [key, value] of featureAttempts) if (value.until <= now) featureAttempts.delete(key);
  const attempt = featureAttempts.get(req.featureUid) || {count:0, until:now+15*60000};
  if (attempt.count >= 5) return res.status(429).json({error:'Too many attempts. Try again later.'});
  const hash = s => featureCrypto.createHash('sha256').update(s).digest();
  if (!featureCrypto.timingSafeEqual(hash(secret), hash(String(req.headers['x-feature-passcode'] || '')))) {
    attempt.count++; featureAttempts.set(req.featureUid, attempt);
    return res.status(403).json({error:'Incorrect passcode.'});
  }
  featureAttempts.delete(req.featureUid); next();
}
async function featurePublic(data) {
  if (data.deleted === true || data.hidden === true || data.isPrivate === true || data.visibility === 'private') return false;
  const type = String(data.groupType || '').toLowerCase();
  if (type && type !== 'public') return false;
  if (!data.groupId) return true;
  if (!featureIdOK(data.groupId)) return false;
  const group = await db.collection('groups').doc(data.groupId).get();
  return group.exists && group.get('deleting') !== true && group.get('type') === 'public';
}
const featureRef = (collection,id) => db.collection('featuredContent').doc(`${collection}_${id}`);
app.post('/developer/feature-login', featureAuth, featureAdmin, (req,res) => res.json({ok:true}));
app.get('/developer/feature-content', featureAuth, featureAdmin, async (req,res) => {
  try {
    const collection = req.query.collection;
    if (!featureCollections.includes(collection)) return res.status(400).json({error:'Invalid collection.'});
    const scope = req.query.scope || 'all';
    const filter = String(req.query.filter || '').trim();
    if (!['all','user','group'].includes(scope) || (scope !== 'all' && !filter)) {
      return res.status(400).json({error:'Choose a user or group.'});
    }
    let query = db.collection(collection);
    if (scope !== 'all') {
      const source = db.collection(scope === 'user' ? 'users' : 'groups');
      const value = filter.replace(/^@/, '');
      let ownerId = null;
      if (featureIdOK(value)) {
        const direct = await source.doc(value).get();
        if (direct.exists) ownerId = direct.id;
      }
      if (!ownerId) {
        const fields = scope === 'user' ? ['handle','username'] : ['groupHandle','handle','groupName'];
        const matches = new Set();
        for (const field of fields) {
          for (const candidate of new Set([value, '@'+value])) {
            const found = await source.where(field,'==',candidate).limit(2).get();
            found.docs.forEach(doc => matches.add(doc.id));
          }
        }
        if (matches.size !== 1) return res.status(400).json({error:'No unique match. Use the exact user or group ID.'});
        ownerId = [...matches][0];
      }
      query = query.where(scope === 'user' ? 'userId' : 'groupId','==',ownerId);
    }
    query = query.orderBy(admin.firestore.FieldPath.documentId()).limit(30);
    if (featureIdOK(req.query.after)) query = query.startAfter(req.query.after);
    const snap = await query.get();
    const items = await Promise.all(snap.docs.map(async doc => {
      const d = doc.data(); const eligible = await featurePublic(d);
      if (scope !== 'all' && !eligible) return null;
      if (scope === 'user' && d.showHandle === false) return null;
      const f = await featureRef(collection,doc.id).get();
      return {id:doc.id, collection, title:String(eligible ? (d.groupName || d.title || 'Post') : 'Restricted content'),
        text:eligible ? String(d.caption || d.description || d.text || d.title || '').slice(0,300) : '',
        image:eligible && collection === 'posts' ? String(d.imageUrl || '') : '',
        timestamp:d.timestamp?.toMillis?.() || 0, eligible,
        expires:f.get('expiresAt')?.toMillis?.() || 0, showBadge:f.get('showBadge') !== false};
    }));
    res.set('Cache-Control','no-store').json({items:items.filter(Boolean),next:snap.size===30?snap.docs[snap.size-1].id:null});
  } catch(e) { console.error('Feature list:',e.message); res.status(500).json({error:'Unable to load content.'}); }
});
app.post('/developer/feature-content', featureAuth, featureAdmin, async (req,res) => {
  try {
    const {collection,id,hours,showBadge = true,badgeOnly = false} = req.body || {};
    if (!featureCollections.includes(collection) || !featureIdOK(id) || typeof showBadge !== 'boolean' || typeof badgeOnly !== 'boolean' || (!badgeOnly && ![0,24,48].includes(hours))) return res.status(400).json({error:'Invalid selection.'});
    const ref = featureRef(collection,id);
    if (badgeOnly) {
      const existing = await ref.get();
      const expires = existing.get('expiresAt')?.toMillis?.() || 0;
      if (expires <= Date.now()) return res.status(409).json({error:'Recommendation is no longer active.'});
      await ref.update({showBadge});
      return res.json({ok:true,expires,showBadge});
    }
    if (hours === 0) { await ref.delete(); return res.json({ok:true,expires:0}); }
    const doc = await db.collection(collection).doc(id).get();
    if (!doc.exists || !(await featurePublic(doc.data()))) return res.status(403).json({error:'Only public content can be featured.'});
    const expires = Date.now()+hours*3600000;
    await ref.set({collection,id,showBadge,expiresAt:admin.firestore.Timestamp.fromMillis(expires),featuredAt:admin.firestore.FieldValue.serverTimestamp(),featuredBy:req.featureUid});
    res.json({ok:true,expires,showBadge});
  } catch(e) { console.error('Feature write:',e.message); res.status(500).json({error:'Unable to update feature.'}); }
});
// Use a stable expiry + document-ID cursor. The page size is a transport
// batch size, not a limit on the number of recommendations.
const featurePageSize = 40;
function featureCursor(doc) {
  const stamp = doc.get('expiresAt');
  return Buffer.from(JSON.stringify([stamp.seconds, stamp.nanoseconds, doc.id])).toString('base64url');
}
function featureQuery(after) {
  let query = db.collection('featuredContent')
    .where('expiresAt', '>', admin.firestore.Timestamp.now())
    .orderBy('expiresAt', 'desc').orderBy(admin.firestore.FieldPath.documentId(), 'desc');
  if (after) {
    const cursor = JSON.parse(Buffer.from(after, 'base64url').toString('utf8'));
    if (!Array.isArray(cursor) || cursor.length !== 3 ||
        !Number.isSafeInteger(cursor[0]) || !Number.isInteger(cursor[1]) ||
        cursor[1] < 0 || cursor[1] >= 1e9 || typeof cursor[2] !== 'string' || !/^[A-Za-z0-9_-]{1,210}$/.test(cursor[2])) {
      throw new Error('Invalid recommendation cursor.');
    }
    query = query.startAfter(new admin.firestore.Timestamp(cursor[0], cursor[1]), cursor[2]);
  }
  return query.limit(featurePageSize);
}
async function featureReadPage(after, viewerUid) {
  const snap = await featureQuery(after).get();
  const rows = await Promise.all(snap.docs.map(async f => {
    const {collection,id,expiresAt} = f.data();
    if (!featureCollections.includes(collection) || !featureIdOK(id)) return null;
    const doc = await db.collection(collection).doc(id).get();
    if (!doc.exists) return null;
    const d = doc.data();
    const eligible = await featurePublic(d);
    if (viewerUid == null) {
      return {id, collection, title:String(eligible ? (d.groupName || d.title || 'Post') : 'Restricted content'),
        text:eligible ? String(d.caption || d.description || d.text || d.title || '').slice(0,300) : '',
        image:eligible && collection === 'posts' ? String(d.imageUrl || '') : '',
        timestamp:d.timestamp?.toMillis?.() || 0, eligible,
        expires:expiresAt.toMillis(), showBadge:f.get('showBadge') !== false};
    }
    if (!eligible) return null;
    let engaged = Array.isArray(d.likes) && d.likes.includes(viewerUid);
    if (!engaged) {
      // Check all supported comment author field names in parallel.
      const comments = await Promise.all(['userId','senderId','authorId','uid'].map(field =>
        doc.ref.collection('comments').where(field,'==',viewerUid).limit(1).get()));
      engaged = comments.some(c => !c.empty);
    }
    return {key:`${collection}/${id}`,expires:expiresAt.toMillis(),
      showBadge:f.get('showBadge') !== false,engaged};
  }));
  return {items:rows.filter(Boolean), next:snap.size===featurePageSize
    ? featureCursor(snap.docs[snap.docs.length-1]) : null};
}
app.get('/developer/active-recommendations', featureAuth, featureAdmin, async (req,res) => {
  try {
    const page = await featureReadPage(req.query.after || null, null);
    res.set('Cache-Control','no-store').json(page);
  } catch(e) { console.error('Active recommendations:',e.message); res.status(500).json({error:'Unable to load recommendations.'}); }
});
app.get('/featured-content', featureAuth, async (req,res) => {
  try {
    // Updated clients request pages; older clients still receive every item.
    if (req.query.paged === '1') {
      const page = await featureReadPage(req.query.after || null, req.featureUid);
      return res.set('Cache-Control','no-store').json(page);
    }
    const items = [];
    let after = null;
    do {
      const page = await featureReadPage(after, req.featureUid);
      items.push(...page.items);
      after = page.next;
    } while (after);
    res.set('Cache-Control','no-store').json({items});
  } catch(e) { console.error('Featured feed:',e.message); res.status(500).json({error:'Unable to load recommendations.'}); }
});

app.listen(PORT, "0.0.0.0", () => {
  console.log(`Wepree backend listening on port ${PORT}`);
});
