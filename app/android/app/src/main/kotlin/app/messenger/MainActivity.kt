package app.messenger

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Hands Matrix links from other apps to the app, see `SystemLinks` there.
    // One that opened the app waits here until somebody asks for it.
    private var links: MethodChannel? = null
    private var waiting: String? = null
    private var isHeard = false
    private val notices by lazy { SystemNotices(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keeps messages, passphrase and recovery key out of the pictures in the
        // app switcher, which Android stores unencrypted. It also stops
        // screenshots and screen recordings.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        // Not again when Android brings the activity back.
        if (savedInstanceState == null) open(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        notices.connect(flutterEngine.dartExecutor.binaryMessenger)
        isHeard = false
        links = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app/links").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    isHeard = true
                    result.success(waiting)
                    waiting = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        notices.onAnswer(requestCode)
    }

    private fun open(intent: Intent?) {
        notices.open(intent)
        val link = intent?.data ?: return
        if (intent.action != Intent.ACTION_VIEW || link.scheme?.lowercase() != "matrix") return
        if (isHeard) links?.invokeMethod("open", link.toString()) else waiting = link.toString()
    }
}
