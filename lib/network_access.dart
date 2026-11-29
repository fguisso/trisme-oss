import 'dart:io';

import 'package:flutter/services.dart';

class AndroidNetwork {
  static const _channel = MethodChannel('dev.guisso.hermes/network');
  static Future<bool> get vpnActive async =>
      !Platform.isAndroid ||
      await _channel.invokeMethod<bool>('vpnActive') == true;
  static Future<void> openVpnSettings() async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('openVpnSettings');
    }
  }
}
