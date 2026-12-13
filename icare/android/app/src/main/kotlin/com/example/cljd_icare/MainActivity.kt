package com.example.cljd_icare

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import dev.drawdo.datafriend.IdentityStore

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        IdentityStore.install(this)
        super.configureFlutterEngine(flutterEngine)
    }
}
