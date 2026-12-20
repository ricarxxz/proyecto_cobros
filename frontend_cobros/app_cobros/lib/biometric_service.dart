import 'package:local_auth/local_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class BiometricService {
  static final LocalAuthentication _auth = LocalAuthentication();
  static final FlutterSecureStorage _storage = const FlutterSecureStorage();

  static const _emailKey = 'biometric_email';
  static const _passwordKey = 'biometric_password';
  static const _declinedKey = 'biometric_declined';

  static Future<bool> isAvailable() async {
    try {
      return await _auth.canCheckBiometrics || await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<String?> authenticate({String reason = 'Inicia sesión con tu huella'}) async {
    try {
      final result = await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
      return result ? null : 'Autenticación cancelada';
    } catch (e) {
      return 'Error: $e';
    }
  }

  static Future<bool> hasCredentials() async {
    final email = await _storage.read(key: _emailKey);
    final password = await _storage.read(key: _passwordKey);
    return email != null && password != null;
  }

  static Future<void> saveCredentials(String email, String password) async {
    await _storage.write(key: _emailKey, value: email);
    await _storage.write(key: _passwordKey, value: password);
  }

  static Future<Map<String, String>?> getCredentials() async {
    final email = await _storage.read(key: _emailKey);
    final password = await _storage.read(key: _passwordKey);
    if (email == null || password == null) return null;
    return {'email': email, 'password': password};
  }

  static Future<void> deleteCredentials() async {
    await _storage.delete(key: _emailKey);
    await _storage.delete(key: _passwordKey);
  }

  static Future<bool> isDeclined() async {
    return (await _storage.read(key: _declinedKey)) == 'true';
  }

  static Future<void> setDeclined(bool value) async {
    if (value) {
      await _storage.write(key: _declinedKey, value: 'true');
    } else {
      await _storage.delete(key: _declinedKey);
    }
  }
}
