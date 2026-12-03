import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

class ExternalShareService {
  static const MethodChannel _channel =
      MethodChannel('healthmate/external_share');

  static Future<void> shareFiles({
    required List<String> filePaths,
    String? text,
    String? subject,
    String? chooserTitle,
  }) async {
    final existingPaths = filePaths
        .where((p) => p.trim().isNotEmpty && File(p).existsSync())
        .toList(growable: false);

    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>('shareFiles', {
          'paths': existingPaths,
          if (text != null) 'text': text,
          if (subject != null) 'subject': subject,
          if (chooserTitle != null) 'title': chooserTitle,
        });
        return;
      } on MissingPluginException {
        // Fallback to SharePlus below if native channel is unavailable
      } on PlatformException {
        // Fallback to SharePlus below if native share fails
      }
    }

    await SharePlus.instance.share(
      ShareParams(
        files: existingPaths.map((p) => XFile(p)).toList(growable: false),
        text: text,
        subject: subject,
      ),
    );
  }
}
