import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';

class AuthService {
  AuthService._();

  static final AuthService instance = AuthService._();

  SupabaseClient get _client => Supabase.instance.client;

  void _ensureReady() {
    if (!AppConfig.supabaseReady) {
      throw const AuthException('Supabase is not configured. Start app with --dart-define SUPABASE_URL and SUPABASE_ANON_KEY');
    }
  }

  User? get currentUser {
    _ensureReady();
    return _client.auth.currentUser;
  }

  Future<AuthResponse> signInWithEmail({
    required String email,
    required String password,
  }) {
    _ensureReady();
    return _client.auth.signInWithPassword(
      email: email,
      password: password,
    );
  }

  Future<AuthResponse> signUpWithEmail({
    required String email,
    required String password,
    String? fullName,
  }) {
    _ensureReady();
    return _client.auth.signUp(
      email: email,
      password: password,
      data: {
        if (fullName != null && fullName.isNotEmpty) 'full_name': fullName,
      },
    );
  }

  Future<void> signInWithOAuth(OAuthProvider provider) {
    _ensureReady();
    return _client.auth.signInWithOAuth(
      provider,
      redirectTo: 'nihongoai://login-callback',
    );
  }

  Future<void> signOut() {
    _ensureReady();
    return _client.auth.signOut();
  }
}