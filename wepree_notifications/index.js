const express = require("express");
const admin = require("firebase-admin");

const app = express();
app.use(express.json());

// Initialize Firebase Admin using Render's environment variable.
try {
  const serviceAccount = JSON.parse(
    process.env.FIREBASE_SERVICE_ACCOUNT
  );

  admin.initializeApp({
    credential: admin.credential.cert(serviceAccount),
  });

  console.log("Firebase Admin initialized successfully.");
} catch (error) {
  console.error("Firebase Admin initialization failed:", error.message);
  process.exit(1);
}

// Health-check endpoint.
app.get("/", (req, res) => {
  res.status(200).json({
    status: "ok",
    service: "Wepree Notifications Backend",
  });
});

// Temporary notification endpoint.
// Authentication and chat authorization must be implemented
// before accepting notification requests from your Flutter app.
app.post("/send-notification", async (req, res) => {
  try {
    const authHeader = req.headers.authorization || "";
    const idToken = authHeader.startsWith("Bearer ")
      ? authHeader.substring(7)
      : "";

    if (!idToken) {
      return res.status(401).json({
        error: "Missing Firebase ID token",
      });
    }

    // Verify the signed-in Firebase user.
    const decodedToken = await admin.auth().verifyIdToken(idToken);

    // Do not send notifications until the endpoint also verifies
    // the message, recipient, and sender's permission in Firestore.
    return res.status(501).json({
      error: "Notification delivery is not implemented yet.",
      authenticated: true,
      uid: decodedToken.uid,
    });
  } catch (error) {
    console.error("Notification request failed:", error.message);

    return res.status(401).json({
      error: "Authentication failed",
    });
  }
});

// Start the web server on Render's assigned port.
const PORT = process.env.PORT || 10000;

app.listen(PORT, "0.0.0.0", () => {
app.listen(PORT, "0.0.0.0", () => {
  console.log(`Wepree backend listening on port ${PORT}`);
});
