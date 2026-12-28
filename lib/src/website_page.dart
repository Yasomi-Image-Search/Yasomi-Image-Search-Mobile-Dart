import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

final bool showsWebsitesInApp = Platform.isAndroid;

Future<bool> canShowWebsite() async => showsWebsitesInApp;

/// Shows a provider's own page. Cookies and site data are cleared when it closes.
class WebsitePage extends StatefulWidget {
  const WebsitePage({required this.title, required this.uri, super.key});
  final String title;
  final Uri uri;

  @override
  State<WebsitePage> createState() => _WebsitePageState();
}

class _WebsitePageState extends State<WebsitePage> {
  late final WebViewController controller;
  late String host = widget.uri.host;
  bool ready = false;
  bool canGoBack = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    controller =
        WebViewController(
            onPermissionRequest: (request) => unawaited(request.deny()),
          )
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setNavigationDelegate(
            NavigationDelegate(
              // Pages must not launch other apps or load unencrypted addresses.
              onNavigationRequest: (request) =>
                  !request.isMainFrame ||
                      Uri.tryParse(request.url)?.scheme == 'https'
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent,
              onUrlChange: (change) => unawaited(updateLocation(change.url)),
              onPageFinished: (_) {
                if (mounted) setState(() => ready = true);
              },
              onWebResourceError: (error) {
                if (mounted && !ready && (error.isForMainFrame ?? false)) {
                  setState(() => failed = true);
                }
              },
            ),
          )
          ..loadRequest(widget.uri);
  }

  Future<void> updateLocation(String? url) async {
    final back = await controller.canGoBack();
    if (!mounted) return;
    setState(() {
      host = Uri.tryParse(url ?? '')?.host ?? '';
      canGoBack = back;
    });
  }

  Future<void> clear() async {
    await controller.clearLocalStorage();
    await controller.clearCache();
    await WebViewCookieManager().clearCookies();
  }

  @override
  void dispose() {
    unawaited(clear());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !canGoBack,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) unawaited(controller.goBack());
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.title} · $host',
          key: ready ? const Key('website-ready') : null,
        ),
        actions: [
          IconButton(
            tooltip: 'Close ${widget.title}',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      body: failed
          ? Center(child: Text('${widget.title} could not be loaded.'))
          : WebViewWidget(
              controller: controller,
            ),
    ),
  );
}
