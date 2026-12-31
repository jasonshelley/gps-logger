package au.shelley.catch_log

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.InetAddress

/**
 * Looks for Chromecasts on the Wi-Fi (docs/tv-review.md). They announce themselves as
 * _googlecast._tcp, with a name ("fn") and what they can do ("ca", where bit 0 is a screen, so
 * speakers are left out). Answers after 3 s if it has one by then, or else after 8 s.
 */
class TvFinder(context: Context, private val result: MethodChannel.Result) {
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val main = Handler(Looper.getMainLooper())
    private val tvs = LinkedHashMap<String, Map<String, Any>>()
    private val waiting = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var listening = false
    private var done = false

    // Android calls these on a thread of its own. Everything else here runs on the main one.
    private val listener = object : NsdManager.DiscoveryListener {
        override fun onServiceFound(info: NsdServiceInfo) {
            main.post {
                waiting.add(info)
                next()
            }
        }

        override fun onStartDiscoveryFailed(type: String, code: Int) {
            main.post { listening = false; finish() }
        }

        override fun onDiscoveryStarted(type: String) {}
        override fun onDiscoveryStopped(type: String) {}
        override fun onStopDiscoveryFailed(type: String, code: Int) {}
        override fun onServiceLost(info: NsdServiceInfo) {}
    }

    fun start() {
        try {
            nsd.discoverServices("_googlecast._tcp", NsdManager.PROTOCOL_DNS_SD, listener)
            listening = true
        } catch (e: RuntimeException) {
            finish()
            return
        }
        main.postDelayed({ if (tvs.isNotEmpty()) finish() }, 3000)
        main.postDelayed({ finish() }, 8000)
    }

    /** Asks for the next one's address. Android does one at a time. */
    @Suppress("DEPRECATION")
    private fun next() {
        if (resolving || done) return
        val info = waiting.removeFirstOrNull() ?: return
        resolving = true
        nsd.resolveService(info, object : NsdManager.ResolveListener {
            override fun onServiceResolved(found: NsdServiceInfo) {
                main.post { add(found); resolving = false; next() }
            }

            override fun onResolveFailed(failed: NsdServiceInfo, code: Int) {
                main.post { resolving = false; next() }
            }
        })
    }

    @Suppress("DEPRECATION")
    private fun add(info: NsdServiceInfo) {
        fun text(key: String): String? = info.attributes[key]?.let { String(it, Charsets.UTF_8) }
        val can = text("ca")?.toIntOrNull()
        if (can != null && can and 1 == 0) return
        val all: List<InetAddress> =
            if (Build.VERSION.SDK_INT >= 34) info.hostAddresses else listOfNotNull(info.host)
        val host = (all.firstOrNull { it is Inet4Address } ?: all.firstOrNull())?.hostAddress ?: return
        val name = text("fn") ?: text("md") ?: "TV"
        tvs[text("id") ?: host] = mapOf("name" to name, "host" to host, "port" to info.port)
    }

    private fun finish() {
        if (done) return
        done = true
        if (listening) {
            try {
                nsd.stopServiceDiscovery(listener)
            } catch (e: IllegalArgumentException) {
                // it had already stopped
            }
        }
        result.success(tvs.values.toList())
    }
}
