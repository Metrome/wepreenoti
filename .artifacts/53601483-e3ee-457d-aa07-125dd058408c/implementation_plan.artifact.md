# Implementation Plan - Rebranding to Wepree and App-wide Fixes

This plan covers the rebranding of the app from "Ypree" to "Wepree", implementing pending settings features, enhancing the signup process, and fixing various bugs related to counters, voice notes, and group logic.

## Branding Changes
- [ ] Rename the app to **Wepree** across the codebase (Titles, Dialogs, etc.).
- [ ] Update `pubspec.yaml`, `AndroidManifest.xml`, and `Info.plist` with the new app name.
- [ ] Update Splash Screen and App Icon using the provided branding image.

## Authentication & Onboarding
- [ ] **SignUp Page**: Add "User Handle" text field and validate for uniqueness.
- [ ] **Auth Service**: Update registration logic to save the user handle to Firestore.
- [ ] **Onboarding Screen**: Add a new step prompting users to upload a profile picture.

## Settings Screen Implementation
- [ ] **Add/Switch Account**: Implement a basic mechanism to switch between accounts (or a clear placeholder if multi-auth is not supported).
- [ ] **Activity Features**:
    - Verify and fix **Viewing History** logic.
    - Verify and fix **Liked Items** and **Saved Items** fetching logic.
- [ ] **Privacy & Security**: Implement basic toggles for privacy and a "Blocked Users" list.
- [ ] **Help & About**: Update the "About" dialog and provide a basic "Help" link.

## Bug Fixes & Feature Enhancements
- [ ] **Counters**: Fix the logic for follower/following counts to ensure they update correctly in real-time.
- [ ] **Voice Notes**: Debug and fix voice note recording/playback in both `UserChatScreen` and `GroupChatScreen`.
- [ ] **Group Display Logic**:
    - Ensure group name and category are correctly displayed when content is uploaded.
    - Hide names in **Anonymous** groups as per the privacy requirements.
- [ ] **Comment Section**: Locate and fix reported bugs in the comment rendering and posting logic.

## Verification Plan
### Automated Tests
- Check Firestore rules and data structure for handle uniqueness.
- Verify counter increments/decrements in Firestore via cloud function logs or direct DB inspection.

### Manual Verification
- **Rebranding**: Search all screens for any remaining "Ypree" text.
- **Signup**: Test signup with and without handles.
- **Settings**: Open every menu item in Settings and verify functionality.
- **Calling/Voice**: Test voice note recording and playback on physical/emulated devices.
- **Groups**: Create an anonymous group and verify identity protection.
