package au.shelley.catch_log

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppInstaller.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        ReviewChannel.attach(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onDestroy() {
        AppInstaller.detach(this)
        super.onDestroy()
    }
}
