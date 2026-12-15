package app.iduanju.ui.components

import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.iduanju.core.plugin.DomainRule
import app.iduanju.core.util.NetGuard
import app.iduanju.ui.theme.IdjThemeColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Interactive confirmation modal when an idj1 plugin accesses or redirects to an undeclared public domain (#79).
 * Mirrors [SiteVerifyHost] and iOS `PluginDomainAuthorizer`:
 * - Coalesces concurrent requests for the same `(pluginId, host)`.
 * - Serializes prompts so granting `*.root` unlocks queued sibling subdomains immediately without re-prompting.
 * - Caches denials for 60s to prevent popup storms.
 * - Never prompts for IP literals or loopback/private LAN hosts.
 */
object DomainAuthHost {
    enum class Decision {
        ALLOW_HOST,
        ALLOW_WILDCARD,
        DENY,
    }

    data class Pending(
        val pluginId: String,
        val pluginName: String,
        val host: String,
        val wildcard: String?,
        val finish: (Decision) -> Unit,
    )

    private const val DENY_COOLDOWN_MS = 60_000L

    var pending by mutableStateOf<Pending?>(null)
        private set

    private val dialogLock = Any()
    private val inflightLock = Any()
    private val inflight = HashMap<String, InflightCall>()
    private val deniedUntil = ConcurrentHashMap<String, Long>()
    private val mainHandler = Handler(Looper.getMainLooper())

    private class InflightCall {
        val latch = CountDownLatch(1)
        @Volatile var approved = false
    }

    fun clearDenials(pluginId: String? = null) {
        if (pluginId == null) {
            deniedUntil.clear()
        } else {
            val prefix = "$pluginId#"
            for (k in deniedUntil.keys.toList()) {
                if (k.startsWith(prefix)) deniedUntil.remove(k)
            }
        }
    }

    fun requestApprovalBlocking(
        pluginId: String,
        pluginName: String,
        rawHost: String,
        isAlreadyAllowed: () -> Boolean = { false },
        onGrant: (String) -> Unit,
    ): Boolean {
        if (Looper.myLooper() == Looper.getMainLooper()) return false
        val exact = DomainRule.parse(rawHost)?.takeIf { !it.wildcard } ?: return false
        val host = exact.suffix
        if (NetGuard.isIPLiteral(host) || NetGuard.resolvesToBlocked(host)) return false
        if (isAlreadyAllowed()) return true

        val key = "$pluginId#$host"
        val now = System.currentTimeMillis()
        val until = deniedUntil[key]
        if (until != null && until > now) return false

        val call: InflightCall
        val isLeader: Boolean
        synchronized(inflightLock) {
            val existing = inflight[key]
            if (existing != null) {
                call = existing
                isLeader = false
            } else {
                call = InflightCall()
                inflight[key] = call
                isLeader = true
            }
        }

        if (!isLeader) {
            call.latch.await(65, TimeUnit.SECONDS)
            return call.approved || isAlreadyAllowed()
        }

        try {
            val ok = synchronized(dialogLock) {
                if (isAlreadyAllowed()) return@synchronized true
                val untilNow = deniedUntil[key]
                if (untilNow != null && untilNow > System.currentTimeMillis()) return@synchronized false

                val wild = DomainRule.suggestedWildcard(host)
                val latch = CountDownLatch(1)
                val completed = AtomicBoolean(false)
                var chosenDecision = Decision.DENY
                val finishFn: (Decision) -> Unit = { decision ->
                    if (completed.compareAndSet(false, true)) {
                        chosenDecision = decision
                        mainHandler.post { pending = null }
                        latch.countDown()
                    }
                }
                mainHandler.post {
                    pending = Pending(
                        pluginId = pluginId,
                        pluginName = pluginName,
                        host = host,
                        wildcard = wild,
                        finish = finishFn,
                    )
                }
                val signaled = latch.await(60, TimeUnit.SECONDS)
                if (!signaled && completed.compareAndSet(false, true)) {
                    mainHandler.post { pending = null }
                    return@synchronized false
                }
                when (chosenDecision) {
                    Decision.ALLOW_WILDCARD -> {
                        val rule = wild ?: host
                        onGrant(rule)
                        true
                    }
                    Decision.ALLOW_HOST -> {
                        onGrant(host)
                        true
                    }
                    Decision.DENY -> {
                        deniedUntil[key] = System.currentTimeMillis() + DENY_COOLDOWN_MS
                        false
                    }
                }
            }
            call.approved = ok
            return ok
        } finally {
            call.latch.countDown()
            synchronized(inflightLock) {
                inflight.remove(key)
            }
        }
    }

    suspend fun requestApprovalSuspend(
        pluginId: String,
        pluginName: String,
        rawHost: String,
        isAlreadyAllowed: () -> Boolean = { false },
        onGrant: (String) -> Unit,
    ): Boolean = withContext(Dispatchers.IO) {
        requestApprovalBlocking(
            pluginId = pluginId,
            pluginName = pluginName,
            rawHost = rawHost,
            isAlreadyAllowed = isAlreadyAllowed,
            onGrant = onGrant,
        )
    }
}

@Composable
fun DomainAuthHostOverlay() {
    val req = DomainAuthHost.pending ?: return
    val c = IdjThemeColors
    val shape = RoundedCornerShape(24.dp)

    Dialog(
        onDismissRequest = { req.finish(DomainAuthHost.Decision.DENY) },
        properties = DialogProperties(dismissOnClickOutside = false),
    ) {
        Column(
            Modifier
                .widthIn(max = 420.dp)
                .fillMaxWidth()
                .glassSurface(shape, shadowRadius = 24.dp, fallbackAlpha = 2.4f)
                .padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .background(c.accentSoft),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Outlined.Language, contentDescription = null, tint = c.accent, modifier = Modifier.size(22.dp))
            }

            Text(
                "允许插件访问新域名？",
                color = c.text,
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
            )

            Text(
                "插件「${req.pluginName}」请求访问未声明的公网域名：",
                color = c.secondary,
                fontSize = 13.sp,
                textAlign = TextAlign.Center,
            )

            Box(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(c.bg.copy(alpha = 0.65f))
                    .border(0.8.dp, c.cardBorder, RoundedCornerShape(12.dp))
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    req.host,
                    color = c.text,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    fontFamily = FontFamily.Monospace,
                    textAlign = TextAlign.Center,
                )
            }

            Text(
                "部分站点会定期更换域名或使用独立图床/接口域名。授权后会自动保存到该插件的「域名权限」列表中。",
                color = c.tertiary,
                fontSize = 12.sp,
                lineHeight = 17.sp,
                textAlign = TextAlign.Center,
            )

            Spacer(Modifier.height(2.dp))

            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (req.wildcard != null) {
                    PillButton(
                        title = "允许 ${req.wildcard}（含子域名）",
                        modifier = Modifier.fillMaxWidth(),
                        tone = PillTone.Accent,
                        height = 42.dp,
                    ) {
                        req.finish(DomainAuthHost.Decision.ALLOW_WILDCARD)
                    }
                    PillButton(
                        title = "仅允许 ${req.host}",
                        modifier = Modifier.fillMaxWidth(),
                        tone = PillTone.Ink,
                        height = 40.dp,
                    ) {
                        req.finish(DomainAuthHost.Decision.ALLOW_HOST)
                    }
                } else {
                    PillButton(
                        title = "允许 ${req.host}",
                        modifier = Modifier.fillMaxWidth(),
                        tone = PillTone.Accent,
                        height = 42.dp,
                    ) {
                        req.finish(DomainAuthHost.Decision.ALLOW_HOST)
                    }
                }
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    GlassTextButton(
                        text = "拒绝",
                        color = c.secondary,
                        fontSize = 14.sp,
                    ) {
                        req.finish(DomainAuthHost.Decision.DENY)
                    }
                }
            }
        }
    }
}
