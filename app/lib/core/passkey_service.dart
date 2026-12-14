import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

import 'lock/app_lock.dart';

/// Bridges the server's WebAuthn options to Android Credential Manager (via
/// the `passkeys` package) and returns the standard WebAuthn JSON response.
class PasskeyService {
  PasskeyAuthenticator? _instance;

  // Created on first use so that nothing touches the platform plugin until a
  // passkey is actually needed (keeps tests and demo mode plugin-free).
  PasskeyAuthenticator get _auth => _instance ??= PasskeyAuthenticator();

  Future<Map<String, dynamic>> create(Map<String, dynamic> publicKey) async {
    final res = await awayFromEpisto(() => _auth.register(RegisterRequestType.fromJson(publicKey)));
    return res.toJson();
  }

  Future<Map<String, dynamic>> get(Map<String, dynamic> publicKey) async {
    final res = await awayFromEpisto(() => _auth.authenticate(
          AuthenticateRequestType.fromJson(publicKey, preferImmediatelyAvailableCredentials: false),
        ));
    return res.toJson();
  }

  /// The person closed the passkey prompt (not a failure of the phone).
  static bool isCancel(Object error) {
    final name = error.runtimeType.toString();
    return name.contains('Cancel') || error.toString().toLowerCase().contains('cancel');
  }

  /// Turns platform errors into a sentence a person can act on.
  static String explain(Object error) {
    final name = error.runtimeType.toString();
    final text = error.toString();
    if (name.contains('Cancel') || text.contains('cancel')) return 'Passkey request cancelled.';
    if (name.contains('NoCredentials') || text.contains('No credentials')) {
      return 'No EPISTO passkey on this phone. Create an account, or use a recovery code.';
    }
    if (name.contains('SyncAccount')) return 'Sign in to a Google account on this phone to save passkeys.';
    if (name.contains('DomainNotAssociated') || text.contains('RP ID') || text.contains('assetlinks')) {
      return 'This app build is not linked to the server\'s domain yet (Digital Asset Links). See docs/DEPLOYMENT.md.';
    }
    return 'Passkey error: $text';
  }
}
