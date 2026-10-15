# Task List - Rebranding to Wepree and App-wide Fixes

## 1. Rebranding (Wepree)
- [x] Update `pubspec.yaml` name and description.
- [x] Global search and replace "Y Pree", "YPree", "Y-PREE", "ypree" with "Wepree".
- [x] Update Android app label in `AndroidManifest.xml`.
- [x] Update iOS app name in `Info.plist`.
- [x] Update App Icon and Splash Screen asset references.

## 2. Authentication & Onboarding
- [x] Add "User Handle" field to `SignUpPage`.
- [x] Update `AuthService` to store `handle` in Firestore.
- [x] Update registration logic to check for handle uniqueness.
- [x] Add profile picture prompt to `OnboardingScreen`.

## 3. Settings Implementation
- [x] Implement "Add/Switch Account" logic or clear UI feedback.
- [x] Fix/Verify "Viewing History" implementation.
- [x] Fix/Verify "Liked Items" and "Saved Items" implementation.
- [x] Implement "Blocked Users" list UI and logic.

## 4. Bug Fixes & Enhancements
- [x] Fix Follower/Following counter sync in `ProfileScreen`.
- [x] Debug and fix Voice Note recording/playback in chats.
- [x] Update Group display logic for content uploads (handling Anonymous groups).
- [x] Fix Comment Section bugs.
- [x] Standardize "Wepree" branding in all widgets (Home, Loops, Quotes).
