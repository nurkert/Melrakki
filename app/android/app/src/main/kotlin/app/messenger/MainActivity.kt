package app.messenger

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keeps messages, passphrase and recovery key out of the pictures in the
        // app switcher, which Android stores unencrypted. It also stops
        // screenshots and screen recordings.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}
