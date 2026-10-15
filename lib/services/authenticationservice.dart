import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:wepree_beta_3/helper/helperfunctions.dart';
import 'package:wepree_beta_3/model/user.dart' as myuser;
import 'package:wepree_beta_3/services/databaseservice.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  // Convert Firebase user to custom user model
  myuser.User? _userFromFirebaseUser(User? user) {
    return user != null ? myuser.User(uid: user.uid) : null;
  }

  // --------------------------------------------------
  // SIGN IN
  // --------------------------------------------------

  Future<myuser.User?> signInWithEmailAndPassword(
      String email,
      String password,
      ) async {
    try {
      UserCredential result =
      await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );

      final User? user = result.user;

      if (user == null) {
        throw FirebaseAuthException(
          code: 'sign-in-failed',
          message: 'Firebase did not return a user.',
        );
      }

      await HelperFunctions.saveUserLoggedInSharedPreference(true);
      await HelperFunctions.saveUserEmailSharedPreference(email);

      DocumentSnapshot snapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      if (snapshot.exists && snapshot.data() != null) {
        final data = snapshot.data() as Map<String, dynamic>;
        final fullName = data['fullName'] ?? '';

        await HelperFunctions.saveUserNameSharedPreference(fullName);
      }

      return _userFromFirebaseUser(user);
    } catch (e) {
      print("SignIn Error: $e");
      return null;
    }
  }

  // --------------------------------------------------
  // REGISTER
  // --------------------------------------------------

  Future<myuser.User?> registerWithEmailAndPassword(
      String fullName,
      String email,
      String password, {
        String? handle,
      }) async {
    User? firebaseUser;
    bool handleReserved = false;
    String? normalizedHandle;

    try {
      normalizedHandle =
          handle?.trim().toLowerCase() ??
              email.split('@')[0].toLowerCase();

      // --------------------------------------------------
      // 1. CREATE FIREBASE AUTH ACCOUNT
      // --------------------------------------------------

      final UserCredential result =
      await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );

      final User? createdUser = result.user;

      if (createdUser == null) {
        throw FirebaseAuthException(
          code: 'user-creation-failed',
          message: 'Firebase did not return a user after account creation.',
        );
      }

      firebaseUser = createdUser;

      // --------------------------------------------------
      // 2. RESERVE THE HANDLE
      // --------------------------------------------------

      final DocumentReference handleRef =
      FirebaseFirestore.instance
          .collection('handles')
          .doc(normalizedHandle);

      await FirebaseFirestore.instance.runTransaction(
            (transaction) async {
          final DocumentSnapshot snapshot =
          await transaction.get(handleRef);

          if (snapshot.exists) {
            throw FirebaseAuthException(
              code: 'handle-already-in-use',
              message: 'That handle is already taken.',
            );
          }

          transaction.set(handleRef, {
            'uid': createdUser.uid,
            'createdAt': FieldValue.serverTimestamp(),
          });
        },
      );

      handleReserved = true;

      // --------------------------------------------------
      // 3. CREATE USER DOCUMENT
      // --------------------------------------------------

      await DatabaseService().addUserData({
        "fullName": fullName.trim(),
        "handle": normalizedHandle,
        "email": email.trim(),
        "profilePic": "assets/user_icon.png",
        "uid": createdUser.uid,
        "followers": [],
        "following": [],
        "createdAt": FieldValue.serverTimestamp(),
      }, createdUser.uid);

      // --------------------------------------------------
      // 4. INITIALIZE USER COLLECTIONS
      // --------------------------------------------------

      await _initializeUserPostCollections(createdUser.uid);

      // --------------------------------------------------
      // 5. SAVE LOGIN STATE
      // --------------------------------------------------

      await HelperFunctions.saveUserLoggedInSharedPreference(true);
      await HelperFunctions.saveUserNameSharedPreference(fullName);
      await HelperFunctions.saveUserEmailSharedPreference(email);

      return _userFromFirebaseUser(createdUser);
    } catch (e) {
      print("Registration Error: $e");

      // --------------------------------------------------
      // CLEAN UP RESERVED HANDLE
      // --------------------------------------------------

      if (handleReserved && normalizedHandle != null) {
        try {
          await FirebaseFirestore.instance
              .collection('handles')
              .doc(normalizedHandle)
              .delete();
        } catch (cleanupError) {
          print("Handle cleanup error: $cleanupError");
        }
      }

      // --------------------------------------------------
      // CLEAN UP FIREBASE AUTH ACCOUNT
      // --------------------------------------------------

      if (firebaseUser != null) {
        try {
          await firebaseUser.delete();
        } catch (cleanupError) {
          print("Auth cleanup error: $cleanupError");
        }
      }

      rethrow;
    }
  }

  // --------------------------------------------------
  // INITIALIZE USER COLLECTIONS
  // --------------------------------------------------

  Future<void> _initializeUserPostCollections(String uid) async {
    final FirebaseFirestore firestore =
        FirebaseFirestore.instance;

    await firestore.collection('images').doc(uid).set({
      "init": true,
    });

    await firestore.collection('videos').doc(uid).set({
      "init": true,
    });

    await firestore.collection('quotes').doc(uid).set({
      "init": true,
    });
  }

  // --------------------------------------------------
  // SIGN OUT
  // --------------------------------------------------

  Future<void> signOut() async {
    await HelperFunctions.saveUserLoggedInSharedPreference(false);
    await HelperFunctions.saveUserEmailSharedPreference('');
    await HelperFunctions.saveUserNameSharedPreference('');

    await _auth.signOut();
  }
}