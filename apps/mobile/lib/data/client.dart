import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';

bool _privateHost(String host) {
  if (host == 'localhost' || host.endsWith('.local')) return true;
  final address = InternetAddress.tryParse(host);
  if (address == null) return false;
  final raw = address.rawAddress;
  if (address.isLoopback || address.isLinkLocal) return true;
  if (address.type == InternetAddressType.IPv6) return raw.first & 0xfe == 0xfc;
  return raw[0] == 10 ||
      raw[0] == 192 && raw[1] == 168 ||
      raw[0] == 172 && raw[1] >= 16 && raw[1] <= 31;
}

Uri serverOrigin(String address) {
  final text = address.trim();
  const invalid = Failure('Enter a server address with an optional port.');
  if (text.isEmpty || RegExp(r'[\s\\@%]').hasMatch(text)) throw invalid;
  final explicit = text.contains('://');
  final uri = Uri.tryParse(explicit ? text : 'https://$text');
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535 ||
      !['', '/'].contains(uri.path)) {
    throw invalid;
  }
  if (!explicit && _privateHost(uri.host)) return Uri.parse('http://$text');
  if (uri.scheme == 'http' && !_privateHost(uri.host)) {
    throw const Failure('Use HTTPS outside a private network.');
  }
  return Uri.parse(uri.origin);
}

/// Cancel a single media request without closing the profile's shared client.
class MediaCancellation {
  String? _reason;
  void Function()? _abort;
  final _signal = Completer<String>();
  bool get cancelled => _reason != null;

  void check() {
    if (_reason != null) throw Failure(_reason!);
  }

  void onCancel(void Function()? callback) {
    _abort = callback;
    if (cancelled) {
      try { callback?.call(); } catch (_) {}
    }
  }

  void cancel([String reason = 'Playback request changed.']) {
    if (cancelled) return;
    _reason = reason;
    _signal.complete(reason);
    final abort = _abort;
    _abort = null;
    try { abort?.call(); } catch (_) {}
  }

  Future<T> race<T>(Future<T> pending) => Future.any([
    pending,
    _signal.future.then<T>((reason) => throw Failure(reason)),
  ]);
}

/// An authenticated client belongs to exactly one server and one profile.
/// Headers are never forwarded through redirects or placed in media URLs.
class YamClient {
  YamClient(this.origin, {this.session, this.profileKey}) {
    _http.connectionTimeout = const Duration(seconds: 8);
    _http.findProxy = (_) => 'DIRECT';
  }
  final Uri origin;
  String? session, profileKey;
  final _http = HttpClient();
  void Function()? expired;
  void close() => _http.close(force: true);

  Future<HttpClientResponse> _request(
    String path, {
    String method = 'GET',
    Json? data,
    String? range,
    bool authenticate = false,
    bool media = false,
    MediaCancellation? cancellation,
  }) async {
    final url = origin.resolve('/api/$path');
    if (url.origin != origin.origin || !url.path.startsWith('/api/')) {
      throw const Failure('Invalid server request.');
    }
    try {
      cancellation?.check();
      final req = await _http
          .openUrl(method, url)
          .timeout(const Duration(seconds: 12));
      cancellation?.onCancel(() => req.abort(const Failure('Playback request changed.')));
      cancellation?.check();
      req.followRedirects = false;
      final token = session;
      if (token != null) req.cookies.add(Cookie('session', token));
      if (profileKey != null) req.headers.set('X-Yam-Profile', profileKey!);
      if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
      // Byte offsets and lengths are for original media, not compressed HTTP
      // representations. Avoid transformations by intermediaries.
      if (media) req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (data != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(data)));
      }
      final response = await req.close().timeout(const Duration(seconds: 35));
      if (cancellation?.cancelled ?? false) {
        await response.listen((_) {}).cancel();
        cancellation!.check();
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final status = response.statusCode;
        if (status == 401 && token != null) expired?.call();
        String? detail;
        try {
          final payload = await _json(response);
          if (payload is Json && payload['error'] is String) {
            detail = payload['error'];
          }
        } catch (_) {
          /* A reverse proxy may return HTML. */
        }
        if (status >= 300 && status < 400) {
          throw Failure(
            'Use the final server address. Redirects are disabled.',
            status,
          );
        }
        throw Failure(
          detail ?? 'Server returned $status. Please retry.',
          status,
        );
      }
      if (authenticate) {
        final cookie = response.cookies
            .where((e) => e.name == 'session')
            .firstOrNull;
        if (cookie == null ||
            cookie.value.isEmpty ||
            cookie.secure && origin.scheme != 'https') {
          await response.drain<void>();
          throw const Failure(
            'Session unavailable. Check your HTTPS and cookie settings.',
          );
        }
        session = cookie.value;
      }
      return response;
    } on HandshakeException {
      throw const Failure('Check the server certificate and HTTPS address.');
    } on TimeoutException {
      throw const Failure('Server timed out. Check the IP address and port.');
    } on IOException {
      throw const Failure(
        'Cannot reach Yam. Check your connection and server address.',
      );
    }
  }

  Future<dynamic> _json(HttpClientResponse response) async {
    try {
      if (response.headers.contentType?.mimeType != 'application/json') {
        await response.drain<void>().timeout(const Duration(seconds: 10));
        throw const Failure('This address did not return Yam data.');
      }
      return jsonDecode(
        await response
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 30)),
      );
    } on FormatException {
      throw const Failure('The server returned unreadable data.');
    }
  }

  Future<Json> get(String path) async =>
      await _json(await _request(path)) as Json;
  Future<Json> send(
    String path, {
    String method = 'POST',
    Json data = const {},
  }) async =>
      await _json(await _request(path, method: method, data: data)) as Json;

  Future<Json> inspect() async {
    final info = await get('status');
    if (info['application'] != 'Yam' || (info['apiVersion'] ?? 0) < 2) {
      throw const Failure(
        'Check this address or update your Yam server to API v2.',
      );
    }
    return info;
  }

  Future<void> signIn({
    required String name,
    required String password,
    String? key,
    required bool setup,
  }) async {
    await _json(
      await _request(
        setup ? 'setup' : 'login',
        method: 'POST',
        data: {'name': name.trim(), 'password': password, 'key': ?key},
        authenticate: true,
      ),
    );
  }

  Future<Profile> profile() async {
    final user = Profile.fromJson(await get('me'));
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(user.key) ||
        (profileKey != null && profileKey != user.key)) {
      throw const Failure('Profile changed. Sign in again.', 401);
    }
    profileKey = user.key;
    return user;
  }

  Future<Catalogue> catalogue({int size = 1000}) async {
    final songs = <Song>[];
    while (true) {
      final last = songs.lastOrNull?.id;
      final suffix = last == null ? '' : '&before=$last';
      final page =
          await _json(await _request('tracks?limit=$size$suffix')) as List;
      if (last != null && page.isNotEmpty && page.first['id'] >= last) {
        throw const Failure('The library changed. Refresh and retry.');
      }
      songs.addAll(page.map((it) => Song.fromJson(it)));
      if (page.length < size) return Catalogue(songs);
    }
  }

  Future<HttpClientResponse> stream(
    int id, {
    int? start,
    int? end,
    bool mp3 = false,
    bool eq = false,
    Duration offset = Duration.zero,
    MediaCancellation? cancellation,
  }) {
    final suffix = mp3
        ? '?format=mp3&start=${offset.inMilliseconds / 1000}&eq=${eq ? 1 : 0}'
        : '';
    final range = mp3 || start == null
        ? null
        : 'bytes=$start-${end == null ? '' : end - 1}';
    return _request('stream/$id$suffix', range: range, media: true, cancellation: cancellation);
  }

  Future<Uint8List> artwork(String key) async {
    if (!RegExp(r'^[0-9a-f]{64}\.(jpg|png|gif|webp)$').hasMatch(key)) {
      throw const Failure('Invalid cover.');
    }
    final response = await _request('art/$key');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      if (bytes.length + chunk.length > 12 * 1024 * 1024) {
        throw const Failure('Cover too large.');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }
}
