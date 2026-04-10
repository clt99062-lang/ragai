import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:flutter/foundation.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  
  // Singleton instance of GoogleSignIn from the new 7.x API
  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;

  // Stream of auth changes
  Stream<User?> get user => _auth.authStateChanges();

  User? get currentUser => _auth.currentUser;

  /// REQUIRED for google_sign_in 7.x: Call this in main() before use
  Future<void> initialize() async {
    try {
      await _googleSignIn.initialize(
        // IMPORTANT: In version 7.x, Android often requires the Web Client ID 
        // as the serverClientId to properly authenticate with Firebase.
        // If your google-services.json is missing the client_type 3, 
        // paste your "Web Client ID" from Firebase Console here:
        // serverClientId: 'YOUR_WEB_CLIENT_ID_HERE.apps.googleusercontent.com',
      );
    } catch (e) {
      print("[AUTH ERROR] GoogleSignIn initialization failed: $e");
    }
  }

  // Sign in with Google
  Future<User?> signInWithGoogle() async {
    try {
      print("[AUTH] Starting Google Sign-In flow...");
      
      // 1. Try silent sign-in
      GoogleSignInAccount? googleUser = await _googleSignIn.attemptLightweightAuthentication();
      
      // 2. Full auth flow
      if (googleUser == null) {
        print("[AUTH] Attempting interactive authentication...");
        googleUser = await _googleSignIn.authenticate();
      }
    
      // 3. Obtain auth details
      final GoogleSignInAuthentication googleAuth = googleUser.authentication;
      print("[AUTH] Authentication successful. ID Token: ${googleAuth.idToken != null ? 'Present' : 'Missing'}");

      // 4. Request Access Token if needed for Firebase (recommended)
      String? accessToken;
      try {
        final authz = await googleUser.authorizationClient.authorizeScopes([
          'email',
          'profile',
        ]);
        accessToken = authz.accessToken;
        print("[AUTH] Access Token obtained.");
      } catch (e) {
        print("[AUTH WARNING] Access Token request failed: $e. Proceeding with ID Token only.");
      }

      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: accessToken,
        idToken: googleAuth.idToken,
      );

      final UserCredential userCredential = await _auth.signInWithCredential(credential);
      print("[AUTH SUCCESS] Firebase User: ${userCredential.user?.email}");
      return userCredential.user;
    } on FirebaseAuthException catch (e) {
      print("[AUTH ERROR] Firebase Auth Exception: ${e.code} - ${e.message}");
      return null;
    } on GoogleSignInException catch (e) {
      print("[AUTH ERROR] Google Sign-In Configuration Issue: ${e.code}");
      if (e.code == GoogleSignInExceptionCode.clientConfigurationError) {
        print("[AUTH TIP] This usually means your 'google-services.json' is missing the Web Client ID (client_type 3).");
        print("[AUTH TIP] Enable Google Sign-In in Firebase Console and download the NEW google-services.json.");
      }
      return null;
    } catch (e) {
      print("[AUTH ERROR] General Sign-In failed: $e");
      return null;
    }
  }

  // Sign out
  Future<void> signOut() async {
    try {
      if (!kIsWeb) {
        await _googleSignIn.signOut();
      }
      await _auth.signOut();
      print("[AUTH] Successfully signed out.");
    } catch (e) {
      print("[AUTH ERROR] Sign-out failed: $e");
    }
  }
}
