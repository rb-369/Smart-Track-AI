package com.smarttrack.smart_track_mobile

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Telephony
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.smarttrack/sms"
    }

    private var smsChannel: MethodChannel? = null
    private var smsReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        smsChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "readRecentSms" -> {
                    val limit = call.argument<Int>("limit") ?: 1000
                    val sinceMillis = call.argument<Number>("sinceMillis")?.toLong()
                    result.success(readRecentInboxSms(limit, sinceMillis))
                }
                else -> result.notImplemented()
            }
        }

        registerSmsReceiver()
    }

    private fun readRecentInboxSms(limit: Int, sinceMillis: Long? = null): List<Map<String, Any?>> {
        val hasReadPermission = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_SMS
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasReadPermission) {
            return emptyList()
        }

        val messages = mutableListOf<Map<String, Any?>>()
        return try {
            val projection = arrayOf(
                Telephony.Sms.ADDRESS,
                Telephony.Sms.BODY,
                Telephony.Sms.DATE
            )
            val selection = if (sinceMillis != null) "${Telephony.Sms.DATE} >= ?" else null
            val selectionArgs = if (sinceMillis != null) arrayOf(sinceMillis.toString()) else null
            contentResolver.query(
                Telephony.Sms.Inbox.CONTENT_URI,
                projection,
                selection,
                selectionArgs,
                "${Telephony.Sms.DATE} DESC"
            )?.use { cursor ->
                val addressIdx = cursor.getColumnIndex(Telephony.Sms.ADDRESS)
                val bodyIdx = cursor.getColumnIndex(Telephony.Sms.BODY)
                val dateIdx = cursor.getColumnIndex(Telephony.Sms.DATE)

                while (cursor.moveToNext() && messages.size < limit) {
                    val address = if (addressIdx >= 0) cursor.getString(addressIdx) else null
                    val body = if (bodyIdx >= 0) cursor.getString(bodyIdx) else null
                    val date = if (dateIdx >= 0) cursor.getLong(dateIdx) else null

                    if (!body.isNullOrBlank()) {
                        messages.add(
                            mapOf(
                                "address" to address,
                                "body" to body,
                                "date" to date
                            )
                        )
                    }
                }
            }
            messages
        } catch (_: SecurityException) {
            emptyList()
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun registerSmsReceiver() {
        if (smsReceiver != null) return

        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
                try {
                    val smsMessages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
                    for (sms in smsMessages) {
                        val body = sms.messageBody ?: continue
                        val payload = mapOf(
                            "address" to sms.originatingAddress,
                            "body" to body,
                            "date" to sms.timestampMillis
                        )
                        smsChannel?.invokeMethod("onSmsReceived", payload)
                    }
                } catch (_: Exception) {
                    // Ignore malformed broadcasts or detached engine.
                }
            }
        }

        val filter = IntentFilter(Telephony.Sms.Intents.SMS_RECEIVED_ACTION)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                registerReceiver(receiver, filter)
            }
            smsReceiver = receiver
        } catch (_: Exception) {
            // Safe no-op if receiver registration is restricted.
        }
    }

    override fun onDestroy() {
        smsReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
            }
        }
        smsReceiver = null
        smsChannel?.setMethodCallHandler(null)
        smsChannel = null
        super.onDestroy()
    }
}
