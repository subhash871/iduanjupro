import 'dart:io';

/// Desktop `HttpOverrides` ensuring:
/// 1) Loopback (`127.0.0.1`, `localhost`, `::1`) and private LAN NAS hosts ALWAYS connect `DIRECT`,
///    never accidentally routing local `ProxyServer` traffic into an upstream proxy.
/// 2) Direct HTTP(S) `Image.network` fetches honor manual HTTP/HTTPS proxies (and detected OS HTTP proxies),
///    while `direct` mode bypasses ambient `HTTP_PROXY` environment variables.
class IdjDesktopHttpOverrides extends HttpOverrides {
  static String _mode = 'system'; // 'system' | 'manual' | 'direct'
  static String _manualUrl = '';
  static String? _detectedSystemUrl;

  static void install() {
    if (HttpOverrides.current is! IdjDesktopHttpOverrides) {
      HttpOverrides.global = IdjDesktopHttpOverrides();
    }
  }

  static void configure({
    required String mode,
    required String manualUrl,
    String? detectedSystemUrl,
  }) {
    install();
    _mode = mode.trim().isEmpty ? 'system' : mode.trim().toLowerCase();
    _manualUrl = manualUrl.trim();
    _detectedSystemUrl = detectedSystemUrl?.trim();
  }

  static bool isLoopbackOrPrivateHost(String rawHost) {
    final host = rawHost.trim().toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (host.isEmpty) return true;
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host.startsWith('127.') ||
        host.endsWith('.local') ||
        host.endsWith('.lan')) {
      return true;
    }
    final parts = host.split('.');
    if (parts.length == 4) {
      final octets = parts.map(int.tryParse).toList();
      if (octets.every((n) => n != null && n >= 0 && n <= 255)) {
        final a = octets[0]!;
        final b = octets[1]!;
        if (a == 10 ||
            (a == 172 && b >= 16 && b <= 31) ||
            (a == 192 && b == 168) ||
            (a == 169 && b == 254)) {
          return true;
        }
      }
    }
    return false;
  }

  static String? _pacDirectiveForProxyUrl(String raw) {
    if (raw.isEmpty) return null;
    final withScheme = raw.contains('://') ? raw : 'http://$raw';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty || uri.port <= 0) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' || scheme == 'https') {
      final host = uri.host.contains(':') && !uri.host.startsWith('[')
          ? '[${uri.host}]'
          : uri.host;
      return 'PROXY $host:${uri.port}; DIRECT';
    }
    return null;
  }

  static String resolveFindProxy(Uri url) {
    if (isLoopbackOrPrivateHost(url.host)) {
      return 'DIRECT';
    }
    switch (_mode) {
      case 'direct':
        return 'DIRECT';
      case 'manual':
        return _pacDirectiveForProxyUrl(_manualUrl) ?? 'DIRECT';
      default:
        final detected = _detectedSystemUrl;
        if (detected != null && detected.isNotEmpty) {
          final pac = _pacDirectiveForProxyUrl(detected);
          if (pac != null) return pac;
        }
        return HttpClient.findProxyFromEnvironment(url);
    }
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = resolveFindProxy;
    return client;
  }
}
