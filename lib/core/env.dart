import 'package:flutter_dotenv/flutter_dotenv.dart';

class Env {
  /// Never embed server or provider credentials in a mobile application.
  /// Authenticated integrations must be performed by JagX backend services.
  static const _defaultBase = 'https://jagx-ai-v2-api-git-main-jagxs-projects.vercel.app';
  static String get jagxApiKey => '';
  static String get openRouterKey => '';

  /// Public Supabase project configuration.
  static const _defaultSupabaseUrl =
      'https://xxxyqzuwvavqsccnlkxa.supabase.co';
  static const _defaultSupabaseAnon =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inh4eHlxenV3dmF2cXNjY25sa3hhIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODk1NjY4MDcsImV4cCI6MjEwNTE0MjgwN30.pd3D3ULeR90gM7HB8xAlERr8swUyc_aJaIxDqc-vH2Y';

  static String get jagxApiBase {
    final v = (dotenv.env['JAGX_API_BASE'] ?? '').trim();
    if (v.isEmpty) return _defaultBase;
    return v.replaceAll(RegExp(r'/+$'), '');
  }

  static String get supabaseUrl {
    final v = (dotenv.env['SUPABASE_URL'] ?? '').trim();
    if (v.isEmpty) return _defaultSupabaseUrl;
    if (v.contains('xxxyquzw')) return _defaultSupabaseUrl;
    return v;
  }

  static String get supabaseAnonKey {
    final v = (dotenv.env['SUPABASE_ANON_KEY'] ?? '').trim();
    if (v.isEmpty) return _defaultSupabaseAnon;
    return v;
  }

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
