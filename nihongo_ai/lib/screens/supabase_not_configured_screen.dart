import 'package:flutter/material.dart';

class SupabaseNotConfiguredScreen extends StatelessWidget {
  const SupabaseNotConfiguredScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFAF9F7),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(Icons.settings_suggest, size: 64, color: Color(0xFFCC0000)),
                SizedBox(height: 16),
                Text(
                  'Supabase Not Configured',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1F1F1F),
                  ),
                ),
                SizedBox(height: 10),
                Text(
                  'Run the app with SUPABASE_URL and SUPABASE_ANON_KEY using --dart-define to enable Sign In, Sign Up, and social auth.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xFF666666),
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}