const express = require("express");
const admin = require("firebase-admin");

const app = express();
app.use(express.json());

// Initialize Firebase Admin using Render's environment variable.
try {
  const credentials = JSON.parse(
    process.env.FIREBASE_SERVICE_ACCOUNT
  );

  admin.initializeApp({
    credential: admin.credential.cert(credentials),
  });

  console.log("Firebase Admin initialized successfully.");
} catch (error) {
  console.error(
    "Firebase Admin initialization failed:",
    error.message
  );
  process.exit(1);
}

// Health check.
app.get("/", (req, res) => {
  res.status(200).json({
    status: "ok",
    service: "Wepree Notifications Backend",
  });
});

// Authenticated endpoint for testing Firebase Authentication.
// This does not send notifications yet.
app.post("/send-notification", async (req, res) => {
  try {
    const authHeader = req.headers.authorization || "";

    if (!authHeader.startsWith("Bearer ")) {
      return res.status(401).json({
        error: "Missing Firebase ID token",
      });
    }

    const idToken = authHeader.substring(7);
    const decodedToken =
      await admin.auth().verifyIdToken(idToken);

    return res.status(501).json({
      error: "Notification delivery is not implemented yet.",
      authenticated: true,
      uid: decodedToken.uid,
    });
  } catch (error) {
    console.error(
      "Authentication error:",
      error.message
    );

    return res.status(401).json({
      error: "Authentication failed",
    });
  }
});

// Start the server.
const PORT = process.env.PORT || 10000;

app.listen(PORT, "0.0.0.0", () => {
  console.log(
    `Wepree backend listening on port ${PORT}`
  );
});
