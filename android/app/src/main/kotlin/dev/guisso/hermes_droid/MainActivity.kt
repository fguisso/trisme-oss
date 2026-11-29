package dev.guisso.hermes_droid

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.content.Intent
import android.provider.Settings

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(VisualizeWebViewPlugin())
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.guisso.hermes/network")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "vpnActive" -> {
                        val manager = getSystemService(ConnectivityManager::class.java)
                        val capabilities = manager.getNetworkCapabilities(manager.activeNetwork)
                        result.success(capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true)
                    }
                    "openVpnSettings" -> {
                        startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}

private class VisualizeWebViewPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "dev.guisso.hermes/visualize")
        channel?.setMethodCallHandler { call, result ->
            if (call.method != "restrict") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val id = (call.arguments as? Number)?.toLong()
            val view = id?.let { WebViewFlutterAndroidExternalApi.getWebView(binding, it) }
            if (view == null) {
                result.error("missing_view", "Visualize WebView is unavailable.", null)
                return@setMethodCallHandler
            }
            view.settings.apply {
                blockNetworkLoads = true
                allowFileAccess = false
                allowContentAccess = false
                domStorageEnabled = false
            }
            result.success(null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
