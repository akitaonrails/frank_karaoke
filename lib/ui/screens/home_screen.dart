import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../features/party/party_host.dart';
import '../../features/youtube/youtube_webview.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: defaultTargetPlatform == TargetPlatform.macOS
            ? const PartyHost()
            : const YouTubeWebView(),
      ),
    );
  }
}
