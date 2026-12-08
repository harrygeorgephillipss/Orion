/// Build-time configuration. Pass the server with
/// `--dart-define=EPISTO_SERVER_URL=https://your-server.example`; people can
/// also set it on the welcome screen.
abstract final class AppConfig {
  static const String defaultServerUrl = String.fromEnvironment('EPISTO_SERVER_URL');
  static const String appName = 'EPISTO';
  static const String tagline = 'A quieter way to connect.';

  /// Only HTTPS servers are accepted, except local development addresses.
  static String? validateServer(String input) {
    final raw = input.trim();
    if (raw.isEmpty) return 'Enter your server address';
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return 'Use a full address like https://episto.example.com';
    final local = uri.host == 'localhost' || uri.host == '10.0.2.2' || uri.host.startsWith('192.168.');
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && local)) return 'The server must use https://';
    return null;
  }

  static String normalizeServer(String input) {
    var s = input.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}
