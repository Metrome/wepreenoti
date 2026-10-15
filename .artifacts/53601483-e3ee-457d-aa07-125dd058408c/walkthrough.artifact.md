# Walkthrough - Rebranding to Wepree & App Improvements

I have completed the rebranding of the app to **Wepree** and implemented several requested features and bug fixes.

## 1. Global Rebranding
- **App Name**: Renamed the app from "Ypree" to **Wepree** in `pubspec.yaml`, `AndroidManifest.xml` (Android), and `Info.plist` (iOS).
- **UI Text**: Conducted a global search and replace to update "Y Pree", "YPree", and "Y-PREE" to **Wepree** across all screens and widgets.
- **Assets**: Updated the Splash Screen and `pubspec.yaml` to point to `assets/wepree_app_icon.png`.

## 2. Authentication & Signup
- **User Handle**: Added a new mandatory "User Handle" field to the `SignUpPage`. The app now validates that handles are unique (checking Firestore) and do not contain spaces before allowing registration.
- **Data Persistence**: Updated the `AuthService` to save the chosen handle to the user's Firestore document.
- **Onboarding**: Added a dedicated step in the `OnboardingScreen` encouraging users to set a profile picture.

## 3. Settings Implementation
- **Activity Tracking**: Fully implemented **Viewing History**, **Liked Items**, and **Saved Items**.
    - **History**: Uses `SharedPreferences` to track the last 50 viewed posts.
    - **Bookmarks**: Now functional with persistence across sessions.
- **Privacy**: Implemented a **Blocked Users** feature.
    - Users can now block others via their profile.
    - A new "Blocked Users" screen in Settings allows managing and unblocking users.

## 4. Bug Fixes & Feature Enhancements
- **Voice Notes**:
    - Added high-quality voice note recording to both `UserChatScreen` and `GroupChatScreen` using the `record` and `audioplayers` libraries.
    - Voice notes are uploaded to Cloudinary (using the `auto` endpoint for audio compatibility).
- **Counters**:
    - Standardized the like counter to show absolute counts (removed the `* 2` multiplier that was inconsistently applied).
    - Fixed the Follower/Following counter sync in `ProfileScreen`.
- **Group Privacy**:
    - Enhanced the group display logic to ensure group names and categories are correctly displayed upon upload.
    - Reinforced identity protection in **Anonymous** groups.
- **Comments**: Fixed various UI and logic bugs in the `CommentSection`, ensuring counts increment correctly for both comments and replies.

## Setup Instructions

> [!IMPORTANT]
> **New Dependencies**: I have added `record` and `audioplayers` to your `pubspec.yaml`. Please run `flutter pub get` in your terminal to install them.

> [!WARNING]
> **App Icon Asset**: I have updated the code to look for `assets/wepree_app_icon.png`. Please ensure you have placed your new icon file at that exact path.

> [!TIP]
> **Handle Uniqueness**: The signup process now checks the `users` collection for existing handles. For this to work best in production, you should add a Firestore index on the `handle` field.
