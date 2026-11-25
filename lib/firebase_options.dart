import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;

/// Default [FirebaseOptions] for MediScanAI Web Admin Portal.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    return web;
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyD0izop0Q57heBS3qWw0WMkdbiED6rIqJU',
    appId: '1:231460904505:web:f9ad8db6ac64499ac0b7e8',
    messagingSenderId: '231460904505',
    projectId: 'mediscanai1',
    authDomain: 'mediscanai1.firebaseapp.com',
    storageBucket: 'mediscanai1.firebasestorage.app',
  );
}
