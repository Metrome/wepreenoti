
const admin = require("firebase-admin");

if (!admin.apps.length) {
  admin.initializeApp({
    credential: admin.credential.cert(
      JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT)
    ),
  });
}

const db = admin.firestore();
const messaging = admin.messaging();

const DAY_MS = 24 * 60 * 60 * 1000;

async function processUser(doc, cutoff) {
  const data = doc.data();
  const lastActive = data.lastActive;

  if (!lastActive || typeof lastActive.toMillis !== "function") {
    return;
  }

  if (lastActive.toMillis() > cutoff.toMillis()) {
    return;
  }

  // Claim this inactivity period before sending.
  // A transaction prevents concurrent jobs from sending twice.
  const claimed = await db.runTransaction(async (tx) => {
    const fresh = await tx.get(doc.ref);
    if (!fresh.exists) return false;

    const user = fresh.data();
    const last = user.lastActive;
    if (!last || last.toMillis() > cutoff.toMillis()) {
      return false;
    }

    if (user.inactivityRemindersEnabled === false) {
      return false;
    }

    const previous = user.lastInactivityReminderFor;
    if (
      previous &&
      previous.toMillis() === last.toMillis()
    ) {
      return false;
    }

    tx.update(doc.ref, {
      lastInactivityReminderFor: last,
      lastInactivityReminderAt:
        admin.firestore.FieldValue.serverTimestamp(),
    });

    return true;
  });

  if (!claimed) return;

  const tokensSnap = await doc.ref.collection("tokens").get();

  const tokens = [
    ...new Set(
      tokensSnap.docs
        .map((tokenDoc) =>
          tokenDoc.get("token") ||
          tokenDoc.get("Token") ||
          tokenDoc.id
        )
        .filter((token) =>
          typeof token === "string" && token.length > 0
        )
    ),
  ];

  if (tokens.length === 0) return;

  // Avoid sending if the user reopened the app
  // after the transaction.
  const latest = await doc.ref.get();
  if (
    latest.get("lastActive")?.toMillis() !==
    lastActive.toMillis()
  ) {
    return;
  }

  for (let i = 0; i < tokens.length; i += 500) {
    const batch = tokens.slice(i, i + 500);

    const result = await messaging.sendEachForMulticast({
      tokens: batch,

      notification: {
        title: "We Pree 👋",
        body: "It's been a while! Come see what's happening on We Pree.",
      },

      data: {
        type: "inactivity_reminder",
        source: "notification_panel",
      },

      android: {
        priority: "normal",
        notification: {
          channelId: "high_importance_channel",
        },
      },

      apns: {
        payload: {
          aps: {
            sound: "default",
          },
        },
      },
    });

    console.log(
      `User ${doc.id}: ${result.successCount} sent, ` +
      `${result.failureCount} failed`
    );
  }
}

async function run() {
  const cutoff = admin.firestore.Timestamp.fromMillis(
    Date.now() - DAY_MS
  );

  const query = db.collection("users")
    .where("lastActive", "<=", cutoff)
    .orderBy("lastActive")
    .orderBy(admin.firestore.FieldPath.documentId());

  let cursor = null;

  while (true) {
    let page = query.limit(100);
    if (cursor) {
      page = page.startAfter(cursor);
    }

    const snap = await page.get();
    if (snap.empty) break;

    for (const doc of snap.docs) {
      try {
        await processUser(doc, cutoff);
      } catch (error) {
        console.error(`Reminder failed for ${doc.id}:`, error);
      }
    }

    cursor = snap.docs[snap.docs.length - 1];

    if (snap.size < 100) break;
  }

  console.log("Inactivity reminder job complete.");
}

run()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
