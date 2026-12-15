package app.iduanju.ui.tv.components

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.security.SecureRandom
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 电视端文字输入弹层配套的轻量局域网临时 HTTP 服务：
 * 仅在弹层打开期间监听随机端口，手机处于同一局域网扫码即可粘贴发送长订阅网址或账号密码，弹层关闭立即释放端口。
 */
internal class TvLanInputServer(
    private val fieldTitle: String,
    private val placeholder: String,
    private val isSecret: Boolean,
    private val initialValueProvider: () -> String = { "" },
    private val onReceive: (value: String, submit: Boolean) -> Unit,
) : AutoCloseable {
    private val closed = AtomicBoolean(false)
    private val serverSocket = ServerSocket(0).apply { reuseAddress = true }
    val port: Int = serverSocket.localPort
    val token: String = buildString {
        val rnd = ByteArray(4)
        SecureRandom().nextBytes(rnd)
        for (b in rnd) append(String.format("%02x", b.toInt() and 0xFF))
    }
    val lanIp: String? = findLanIpv4()
    val qrUrl: String? = lanIp?.let { "http://$it:$port/q/$token" }

    init {
        Thread({ acceptLoop() }, "tv-lan-qr-input").apply {
            isDaemon = true
            start()
        }
    }

    private fun acceptLoop() {
        while (!closed.get()) {
            val client = try {
                serverSocket.accept()
            } catch (_: Throwable) {
                break
            }
            Thread({ handleClient(client) }, "tv-lan-qr-client").apply {
                isDaemon = true
                start()
            }
        }
    }

    private fun handleClient(socket: Socket) {
        socket.use { s ->
            s.soTimeout = 8_000
            val inp = BufferedInputStream(s.getInputStream())
            val headerBytes = readUntilDoubleCrlf(inp, maxBytes = 8_192) ?: return
            val headerText = headerBytes.toString(Charsets.ISO_8859_1)
            val lines = headerText.split("\r\n")
            val reqLine = lines.firstOrNull()?.split(' ') ?: return
            if (reqLine.size < 2) return
            val method = reqLine[0].uppercase()
            val fullTarget = reqLine[1]
            val qIdx = fullTarget.indexOf('?')
            val path = if (qIdx >= 0) fullTarget.substring(0, qIdx) else fullTarget
            val query = if (qIdx >= 0) fullTarget.substring(qIdx + 1) else ""

            val expectedPath = "/q/$token"
            if (path != expectedPath) {
                writeHttp(s, 403, "text/plain; charset=utf-8", "链接已失效，请重新扫描电视上的二维码".toByteArray(Charsets.UTF_8))
                return
            }

            if (method == "GET") {
                val html = buildMobileHtml(
                    title = fieldTitle,
                    placeholder = placeholder,
                    initialValue = if (isSecret) "" else initialValueProvider(),
                    isSecret = isSecret,
                    postAction = expectedPath,
                )
                writeHttp(s, 200, "text/html; charset=utf-8", html.toByteArray(Charsets.UTF_8))
                return
            }

            if (method == "POST") {
                val contentLen = lines.drop(1)
                    .firstOrNull { it.startsWith("content-length:", ignoreCase = true) }
                    ?.substringAfter(':')
                    ?.trim()
                    ?.toIntOrNull()
                    ?.coerceIn(0, 8_192) ?: 0
                val body = ByteArray(contentLen)
                var off = 0
                while (off < contentLen) {
                    val n = inp.read(body, off, contentLen - off)
                    if (n <= 0) break
                    off += n
                }
                val text = String(body, 0, off, Charsets.UTF_8).trim()
                val submit = parseQueryFlag(query, "submit")
                onReceive(text, submit)
                writeHttp(s, 200, "application/json; charset=utf-8", """{"ok":true}""".toByteArray(Charsets.UTF_8))
                return
            }

            writeHttp(s, 405, "text/plain; charset=utf-8", "Method Not Allowed".toByteArray(Charsets.UTF_8))
        }
    }

    override fun close() {
        if (closed.compareAndSet(false, true)) {
            runCatching { serverSocket.close() }
        }
    }

    companion object {
        private fun parseQueryFlag(query: String, key: String): Boolean {
            if (query.isEmpty()) return false
            for (pair in query.split('&')) {
                val eq = pair.indexOf('=')
                val k = if (eq >= 0) pair.substring(0, eq) else pair
                val v = if (eq >= 0) URLDecoder.decode(pair.substring(eq + 1), "UTF-8") else ""
                if (k == key) return v == "1" || v.equals("true", ignoreCase = true)
            }
            return false
        }

        private fun readUntilDoubleCrlf(inp: BufferedInputStream, maxBytes: Int): ByteArray? {
            val out = ByteArrayOutputStream()
            var state = 0
            while (out.size() < maxBytes) {
                val b = inp.read()
                if (b < 0) return null
                out.write(b)
                state = when {
                    (state == 0 || state == 2) && b == '\r'.code -> state + 1
                    (state == 1 || state == 3) && b == '\n'.code -> state + 1
                    b == '\r'.code -> 1
                    else -> 0
                }
                if (state == 4) return out.toByteArray()
            }
            return null
        }

        private fun writeHttp(socket: Socket, code: Int, contentType: String, body: ByteArray) {
            val status = when (code) {
                200 -> "200 OK"
                403 -> "403 Forbidden"
                else -> "$code Error"
            }
            val header = buildString {
                append("HTTP/1.1 ").append(status).append("\r\n")
                append("Content-Type: ").append(contentType).append("\r\n")
                append("Content-Length: ").append(body.size).append("\r\n")
                append("Cache-Control: no-store\r\n")
                append("Connection: close\r\n\r\n")
            }.toByteArray(Charsets.ISO_8859_1)
            runCatching {
                val out = socket.getOutputStream()
                out.write(header)
                out.write(body)
                out.flush()
            }
        }

        private fun escapeHtml(s: String): String = buildString(s.length) {
            for (ch in s) {
                when (ch) {
                    '&' -> append("&amp;")
                    '<' -> append("&lt;")
                    '>' -> append("&gt;")
                    '"' -> append("&quot;")
                    '\'' -> append("&#39;")
                    else -> append(ch)
                }
            }
        }

        internal fun findLanIpv4(): String? = runCatching {
            val candidates = ArrayList<Pair<Int, String>>()
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return null
            while (ifaces.hasMoreElements()) {
                val nif = ifaces.nextElement()
                val name = nif.name?.lowercase().orEmpty()
                if (!nif.isUp || nif.isLoopback || nif.isVirtual) continue
                if (name.startsWith("tun") || name.startsWith("ppp") || name.startsWith("docker") || name.startsWith("dummy")) continue
                val addrs = nif.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        val ip = addr.hostAddress ?: continue
                        val prio = when {
                            ip.startsWith("192.168.") -> 0
                            ip.startsWith("10.") -> 1
                            addr.isSiteLocalAddress -> 2
                            else -> 3
                        }
                        candidates.add(prio to ip)
                    }
                }
            }
            candidates.minByOrNull { it.first }?.second
        }.getOrNull()

        private fun buildMobileHtml(
            title: String,
            placeholder: String,
            initialValue: String,
            isSecret: Boolean,
            postAction: String,
        ): String {
            val safeTitle = escapeHtml(title)
            val safeHint = escapeHtml(placeholder.ifEmpty { "粘贴要发送到电视的内容" })
            val safeInit = escapeHtml(initialValue)
            val inputHtml = if (isSecret) {
                """<input id="val" type="password" placeholder="$safeHint" autocomplete="off" />"""
            } else {
                """<textarea id="val" rows="4" placeholder="$safeHint">$safeInit</textarea>"""
            }
            return """<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
<title>i短剧 · 电视扫码快输</title>
<style>
*{box-sizing:border-box}
body{margin:0;padding:24px 18px;background:#0e0e12;color:#f5f5f7;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif}
.card{max-width:460px;margin:0 auto;background:#18181f;border:1px solid rgba(255,255,255,.12);border-radius:18px;padding:20px}
.badge{display:inline-block;padding:3px 10px;border-radius:99px;background:rgba(197,248,42,.15);color:#c5f82a;font-size:12px;font-weight:700}
h1{font-size:20px;margin:10px 0 6px}
p{color:#9ca3af;font-size:13px;margin:0 0 14px;line-height:1.5}
textarea,input{width:100%;background:#0e0e12;color:#fff;border:1px solid rgba(255,255,255,.18);border-radius:12px;padding:12px;font-size:15px;outline:none}
textarea:focus,input:focus{border-color:#c5f82a}
.btns{display:flex;flex-direction:column;gap:10px;margin-top:16px}
button{width:100%;border:0;border-radius:99px;padding:13px 16px;font-size:15px;font-weight:700;cursor:pointer}
.pri{background:#c5f82a;color:#0b0b0f}
.sec{background:rgba(255,255,255,.09);color:#f5f5f7}
#msg{margin-top:12px;font-size:13px;text-align:center;min-height:20px;color:#c5f82a}
</style>
</head>
<body>
<div class="card">
  <span class="badge">i短剧 TV 扫码输入</span>
  <h1>$safeTitle</h1>
  <p>在下方粘贴或输入内容，点击发送即可同步到电视。</p>
  $inputHtml
  <div class="btns">
    <button class="pri" type="button" onclick="send(1)">发送到电视并确定</button>
    <button class="sec" type="button" onclick="send(0)">仅填入电视输入框</button>
  </div>
  <div id="msg"></div>
</div>
<script>
async function send(submit){
  var el=document.getElementById('val'),m=document.getElementById('msg');
  var v=(el.value||'').trim();
  if(!v&&submit){m.style.color='#f87171';m.textContent='请先粘贴或输入内容';return;}
  m.style.color='#9ca3af';m.textContent='正在发送到电视…';
  try{
    var r=await fetch('$postAction?submit='+submit,{method:'POST',headers:{'Content-Type':'text/plain;charset=utf-8'},body:v});
    if(r.ok){m.style.color='#c5f82a';m.textContent=submit?'✓ 已发送并在电视上确认！':'✓ 已填入电视输入框！';}
    else{m.style.color='#f87171';m.textContent='发送失败（二维码已过期，请在电视重新打开）';}
  }catch(e){m.style.color='#f87171';m.textContent='网络异常，请确认手机与电视连接同一局域网';}
}
</script>
</body>
</html>"""
        }
    }
}
