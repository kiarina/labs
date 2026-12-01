import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:webview_all_windows/webview_all_windows.dart' as wa;
import 'package:webview_platform_interface/webview_platform_interface.dart'
    as wpi;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// Serves the built bridge page (web/dist) on loopback only.
class LoopbackServer {
  LoopbackServer(this.root);

  final String root;
  HttpServer? _server;

  Uri get origin => Uri.parse('http://127.0.0.1:${_server!.port}/');

  static const _types = {
    '.html': 'text/html; charset=utf-8',
    '.js': 'text/javascript; charset=utf-8',
    '.mjs': 'text/javascript; charset=utf-8',
    '.wasm': 'application/wasm',
    '.json': 'application/json',
  };

  Future<void> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen((request) async {
      final response = request.response;
      var path = Uri.decodeComponent(request.uri.path);
      if (path.endsWith('/')) path = '${path}index.html';
      final file = File('$root$path');
      if (path.contains('..') || !await file.exists()) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final dot = path.lastIndexOf('.');
      response.headers
        ..set('Content-Type',
            _types[dot < 0 ? '' : path.substring(dot)] ?? 'application/octet-stream')
        ..set('Cache-Control', 'no-store');
      await response.addStream(file.openRead());
      await response.close();
    });
  }

  Future<void> close() async => _server?.close(force: true);
}

/// The WebView that runs ARDY Mini, and its message channel: WKWebView
/// through `webview_flutter` on macOS, WebView2 through
/// `webview_all_windows` on Windows (`webview_flutter` has no Windows).
class ArdyBridge {
  ArdyBridge(this.pageUrl);

  final Uri pageUrl;
  WebViewController? _wk;
  wa.WindowsWebViewController? _win;
  wa.WindowsWebViewWidget? _winWidget;
  final _events = StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get events => _events.stream;

  void _onMessage(String message) {
    try {
      _events.add((jsonDecode(message) as Map).cast<String, dynamic>());
    } catch (e) {
      debugPrint('[bridge] bad message: $e');
    }
  }

  void create() {
    if (Platform.isWindows) {
      final c = wa.WindowsWebViewController(
        const wa.WindowsWebViewControllerCreationParams(),
      );
      _win = c;
      _winWidget = wa.WindowsWebViewWidget(
        wa.WindowsWebViewWidgetCreationParams(controller: c),
      );
      c.setJavaScriptMode(wpi.JavaScriptMode.unrestricted);
      c.addJavaScriptChannel(
        wpi.JavaScriptChannelParams(
          name: 'ArdyHost',
          onMessageReceived: (m) => _onMessage(m.message),
        ),
      );
      c.loadRequest(wpi.LoadRequestParams(uri: pageUrl));
      return;
    }
    final params = WebKitWebViewControllerCreationParams(
      mediaTypesRequiringUserAction: const {},
    );
    final c = WebViewController.fromPlatformCreationParams(params)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'ArdyHost',
        onMessageReceived: (m) => _onMessage(m.message),
      )
      ..loadRequest(pageUrl);
    if (c.platform case final WebKitWebViewController wk) {
      wk.setInspectable(true);
    }
    _wk = c;
  }

  /// The web view, to place in the widget tree (it must be in it to run).
  Widget build(BuildContext context) => _winWidget != null
      ? _winWidget!.build(context)
      : WebViewWidget(controller: _wk!);

  /// Sends a command to the page; returns its synchronous reply.
  Future<Map<String, dynamic>> command(Map<String, dynamic> command) async {
    final arg = jsonEncode(jsonEncode(command));
    final js = 'window.ardyBridge.command($arg)';
    final Object raw = _win != null
        ? await _win!.runJavaScriptReturningResult(js)
        : await _wk!.runJavaScriptReturningResult(js);
    var text = raw is String ? raw : '$raw';
    // Some platforms wrap the returned string in one more JSON layer.
    if (text.startsWith('"')) text = jsonDecode(text) as String;
    return (jsonDecode(text) as Map).cast<String, dynamic>();
  }
}
