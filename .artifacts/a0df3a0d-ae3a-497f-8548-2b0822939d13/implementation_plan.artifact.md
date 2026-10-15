# Unified PostCard Refactoring Plan

The goal is to merge the two existing `PostCard` implementations (one in [`postcard.dart`](file:///C:/Users/Dell%20User/AndroidStudioProjects/y_pree_beta_3/lib/widgets/postcard.dart) and one duplicated in [`homewidget.dart`](file:///C:/Users/Dell%20User/AndroidStudioProjects/y_pree_beta_3/lib/widgets/homewidget.dart)) into a single, robust component. This will fix the compilation errors in [`pollnote.dart`](file:///C:/Users/Dell%20User/AndroidStudioProjects/y_pree_beta_3/lib/widgets/pollnote.dart) and [`homewidget.dart`](file:///C:/Users/Dell%20User/AndroidStudioProjects/y_pree_beta_3/lib/widgets/homewidget.dart).

## Proposed Changes

### [Component Name] Widgets & Services

#### [MODIFY] [postcard.dart](file:///C:/Users/Dell%20User/AndroidStudioProjects/y_pree_beta_3/lib/widgets/postcard.dart)
- Update the constructor to accept optional parameters: `isMember`, `allPosts`, and `initialIndex`.
- Merge the feature set from the `homewidget.dart` version:
    - **Bookmarking:** Local persistence using `SharedPreferences`.
    - **Join Group:** Logic to join public/private groups.
    - **Delete Post:** Admin-only delete functionality.
    - **Group Profile Link:** Tapping group info navigates to `GroupProfileScreen`.
- Retain the superior UI features from the current `postcard.dart`:
    - **Media Support:** `CachedNetworkImage` and Video playback (Chewie).
    - **Theme Awareness:** Full support for dark mode/light mode using `ThemeProvider`.

#### [MODIFY] [homewidget.dart](file:///C:/Users/Dell%20User/AndroidStudioProjects/y_pree_beta_3/lib/widgets/homewidget.dart)
- Remove the local `PostCard` and `_PostCardState` definitions.
- Import `postcard.dart`.
- Update the `ListView.builder` to pass the `DocumentSnapshot` directly to the unified `PostCard`, removing the need for manual data extraction in the builder.

#### [MODIFY] [pollnote.dart](file:///C:/Users/Dell%20User/AndroidStudioProjects/y_pree_beta_3/lib/widgets/pollnote.dart)
- Fix the `_viewPreview` method:
    - Correct the syntax error (`post: mockDoc`).
    - Remove the redundant individual field parameters.
    - Pass a `PostService` instance.

## Verification Plan

### Automated Tests
- I will verify the code compiles without errors.

### Manual Verification
1.  **Poll Preview:** Open a poll and click "View Fullscreen" to ensure the `PostCard` rendered with `MockDocument` displays correctly.
2.  **Home Feed:** Ensure posts in the main feed show group info, media, and action buttons (like, comment, share, bookmark).
3.  **Group Actions:** Verify "Join" button appears and works for non-members.
4.  **Admin Actions:** Verify "Delete" button appears for group admins.
