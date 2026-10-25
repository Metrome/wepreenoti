"use strict";

// Add to your EXISTING Render Express app after Firebase Admin initialization:
// require("./panel_notifications")(app, admin);
// This module does not replace the existing /send-notification route.
module.exports = function registerPanelNotifications(app, admin) {
  const db = admin.firestore();
  const messaging = admin.messaging();

  async function validateActor(actorId, recipientId, data) {
    const type = String(data.type || "");
    const groupId = String(data.groupId || "");
    const senderId = String(data.senderId || "");
    const requesterId = String(data.requesterId || "");

    if (type === "wepree_request" || type === "wepree_back") {
      if (senderId !== actorId || recipientId === actorId) return false;
      const interactionId = [actorId, recipientId].sort().join("_");
      const interaction = await db.collection("wepree_interactions")
        .doc(interactionId).get();
      if (!interaction.exists || !(interaction.get("wepreeBy") || []).includes(actorId)) return false;
      if (type === "wepree_back" && interaction.get("isMutual") !== true) return false;
      return true;
    }

    if (!groupId) return false;
    const group = await db.collection("groups").doc(groupId).get();
    if (!group.exists) return false;
    const adminId = String(group.get("adminId") || group.get("admin") || "");

    if (type === "join_request") {
      if (actorId !== requesterId || recipientId !== adminId) return false;
      const request = await group.ref.collection("joinRequests").doc(actorId).get();
      return request.exists;
    }

    if (type === "join_request_approved" || type === "join_request_rejected") {
      if (actorId !== adminId || actorId === recipientId) return false;
      const request = await group.ref.collection("joinRequests").doc(recipientId).get();
      return request.exists && request.get("status") ===
        (type === "join_request_approved" ? "approved" : "rejected");
    }

    if (type === "poll_approval") {
      if (recipientId !== adminId || !data.pollId) return false;
      const poll = await group.ref.collection("messages")
        .doc(String(data.pollId)).get();
      return poll.exists && poll.get("senderId") === actorId;
    }

    // Unknown notification types must be explicitly verified before enabling.
    return false;
  }

  app.post("/send-panel-notification", async (req, res) => {
    try {
      const authHeader = String(req.headers.authorization || "");
      if (!authHeader.startsWith("Bearer ")) {
        return res.status(401).json({error: "Missing Firebase ID token"});
      }
      const decoded = await admin.auth().verifyIdToken(authHeader.slice(7));
      const actorId = decoded.uid;
      const {recipientId, notificationId} = req.body || {};
      const valid = (s) => typeof s === "string" && s.length > 0 &&
        s.length <= 200 && !s.includes("/");
      if (!valid(recipientId) || !valid(notificationId)) {
        return res.status(400).json({error: "Invalid notification reference"});
      }

      const ref = db.collection("users").doc(recipientId)
        .collection("notifications").doc(notificationId);
      const snapshot = await ref.get();
      if (!snapshot.exists) return res.status(404).json({error: "Notification not found"});
      const data = snapshot.data();
      if (!(await validateActor(actorId, recipientId, data))) {
        return res.status(403).json({error: "Not authorized for this notification"});
      }

      // Atomic reservation reduces duplicate sends from repeated client requests.
      // A 90-second expired lease permits retry after interrupted sends.
      const now = Date.now();
      const claimed = await db.runTransaction(async (tx) => {
        const fresh = await tx.get(ref);
        const d = fresh.data() || {};
        const lease = d.panelPushLeaseUntil?.toMillis?.() || 0;
        if (d.panelPushStatus === "sent" ||
            (d.panelPushStatus === "sending" && lease > now)) return false;
        tx.update(ref, {
          panelPushStatus: "sending",
          panelPushLeaseUntil: admin.firestore.Timestamp.fromMillis(now + 90000),
        });
        return true;
      });
      if (!claimed) return res.status(200).json({success: true, skipped: "already processing or sent"});

      try {
        const tokenDocs = await db.collection("users").doc(recipientId)
          .collection("tokens").get();
        const tokenPairs = tokenDocs.docs.map((doc) => ({
          docRef: doc.ref,
          token: String(doc.get("token") || doc.id),
        })).filter((entry) => entry.token);
        const tokenToRef = new Map(tokenPairs.map((entry) => [entry.token, entry.docRef]));
        const tokens = [...tokenToRef.keys()];
        let sent = 0;
        let failed = 0;
        const staleRefs = [];
        for (let i = 0; i < tokens.length; i += 500) {
          const batch = tokens.slice(i, i + 500);
          const result = await messaging.sendEachForMulticast({
            tokens: batch,
            notification: {
              title: "Wepree",
              body: String(data.message || "You have a new notification").slice(0, 180),
            },
            data: {
              type: "notification_panel",
              source: "notification_panel",
              screen: "notifications",
              notificationId,
            },
            android: {
              priority: "high",
              notification: {channelId: "high_importance_channel"},
            },
          });
          sent += result.successCount;
          failed += result.failureCount;
          result.responses.forEach((entry, index) => {
            if (["messaging/registration-token-not-registered",
                  "messaging/invalid-registration-token"].includes(entry.error?.code)) {
              staleRefs.push(tokenToRef.get(batch[index]));
            }
          });
        }
        await Promise.all(staleRefs.filter(Boolean).map((r) => r.delete().catch(console.error)));
        await ref.update({
          panelPushStatus: "sent",
          panelPushSentAt: admin.firestore.FieldValue.serverTimestamp(),
          panelPushDeviceCount: sent,
          panelPushLeaseUntil: admin.firestore.FieldValue.delete(),
        });
        return res.status(200).json({success: true, sent, failed});
      } catch (error) {
        await ref.update({
          panelPushStatus: "failed",
          panelPushLeaseUntil: admin.firestore.FieldValue.delete(),
        }).catch(console.error);
        throw error;
      }
    } catch (error) {
      console.error("Panel notification failed:", error);
      if (String(error.code || "").startsWith("auth/")) {
        return res.status(401).json({error: "Invalid Firebase token"});
      }
      return res.status(500).json({error: "Unable to send panel notification"});
    }
  });
};
