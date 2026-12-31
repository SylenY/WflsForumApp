package com.wflswiki.teahouse

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject as J
import org.jsoup.Jsoup

const val FORUM = "https://forum.wflswiki.com"
const val AI = "https://ai.wflswiki.com"

fun json(vararg fields: Pair<String, Any?>) =
    J().apply { fields.forEach { put(it.first, it.second ?: J.NULL) } }

fun J.str(key: String) = if (isNull(key)) "" else optString(key, "")

fun J.obj(key: String) = optJSONObject(key) ?: J()

fun J.list(key: String): List<J> =
    optJSONArray(key)
        ?.let { array -> (0 until array.length()).mapNotNull { array.optJSONObject(it) } }
        .orEmpty()

fun J.yes(key: String) = optBoolean(key, false)

val J.id
    get() = str("id")
val J.a
    get() = obj("attributes")
val J.name
    get() = a.str("displayName").ifBlank { a.str("username").ifBlank { "茶友" } }

fun J.rel(key: String) = obj("relationships").obj(key)

fun ref(type: String, id: String) = json("type" to type, "id" to id)

fun one(type: String, id: String) = json("data" to ref(type, id))

fun row(type: String, attrs: J, relations: J = J()) =
    json(
        "data" to
            json("type" to type, "attributes" to attrs).apply {
                if (relations.length() > 0) put("relationships", relations)
            }
    )

fun plain(html: String): String =
    Jsoup.parseBodyFragment(html)
        .apply {
            select("img[alt]").forEach { it.after(org.jsoup.nodes.TextNode(it.attr("alt"))) }
            select("br,p,li,blockquote").forEach { it.after(org.jsoup.nodes.TextNode("\n")) }
        }
        .body()
        .wholeText()
        .trim()

class Doc(val raw: J) {
    val data = raw.obj("data")
    val rows = raw.list("data")
    private val index = raw.list("included").associateBy { it.str("type") to it.id }

    fun resource(link: J) = index[link.str("type") to link.id] ?: link

    fun related(item: J, key: String) = item.rel(key).list("data").map(::resource)

    fun single(item: J, key: String = "user") = resource(item.rel(key).obj("data"))

    val next
        get() =
            raw.obj("links")
                .str("next")
                .takeIf { it.isNotBlank() }
                ?.let {
                    val u = FORUM.toHttpUrl().resolve(it) ?: return@let null
                    u.queryParameterNames
                        .filter { key -> key.startsWith("page[") }
                        .associateWith { key -> u.queryParameter(key).orEmpty() }
                        .takeIf { map -> map.isNotEmpty() }
                }
}

data class Record(val item: J, val doc: Doc) {
    val user
        get() = doc.single(item)

    val id
        get() = item.id

    val a
        get() = item.a
}

class ApiError(val status: Int, message: String) : Exception(message)

fun Throwable.notice() =
    when (this) {
        is ApiError,
        is IllegalArgumentException -> message ?: "请求失败"
        is java.io.IOException -> "网络连接失败，请检查网络后重试"
        else -> "无法处理返回的内容，请稍后重试"
    }

// Keep only the forum remember cookie across restarts. The key remains in Android Keystore.
class Remember(context: Context, namespace: String = "session") {
    private val prefs = context.getSharedPreferences(namespace, Context.MODE_PRIVATE)
    private val alias =
        if (namespace == "session") "teahouse.remember.v1" else "teahouse.remember.$namespace"

    private fun key() =
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.getKey(alias, null)
            ?: KeyGenerator.getInstance("AES", "AndroidKeyStore")
                .apply {
                    init(
                        KeyGenParameterSpec.Builder(
                                alias,
                                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                            )
                            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                            .build()
                    )
                }
                .generateKey()

    fun clear() = prefs.edit().clear().apply()

    fun save(cookie: Cookie) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val bytes = cipher.iv + cipher.doFinal(cookie.toString().toByteArray())
        prefs.edit().putString("value", Base64.encodeToString(bytes, Base64.NO_WRAP)).apply()
    }

    fun load(): Cookie? =
        runCatching {
                val bytes =
                    Base64.decode(prefs.getString("value", null) ?: return null, Base64.NO_WRAP)
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
                Cookie.parse(FORUM.toHttpUrl(), String(cipher.doFinal(bytes, 12, bytes.size - 12)))
            }
            .getOrNull()
}

class Jar(initial: Cookie? = null) : CookieJar {
    private val values = mutableListOf<Cookie>().apply { if (initial != null) add(initial) }

    @Synchronized
    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        values.removeAll { it.expiresAt <= System.currentTimeMillis() }
        return values.filter { it.matches(url) }
    }

    @Synchronized
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        cookies.forEach { c ->
            values.removeAll { it.name == c.name && it.domain == c.domain && it.path == c.path }
            if (c.expiresAt > System.currentTimeMillis()) values.add(c)
        }
    }
}

class Api(initial: Cookie? = null, val forum: String = FORUM, val ai: String = AI) {
    private val jar = Jar(initial)
    val client =
        OkHttpClient.Builder()
            .cookieJar(jar)
            .followRedirects(false)
            .followSslRedirects(false)
            .readTimeout(90, TimeUnit.SECONDS)
            .connectTimeout(15, TimeUnit.SECONDS)
            .retryOnConnectionFailure(false)
            .build()

    fun remember() =
        jar.loadForRequest(forum.toHttpUrl()).firstOrNull {
            it.name.endsWith("remember") && it.persistent
        }

    private fun sameOrigin(url: HttpUrl, base: HttpUrl) =
        url.scheme == base.scheme &&
            url.host == base.host &&
            url.port == base.port &&
            url.username.isEmpty() &&
            url.password.isEmpty()

    private fun trusted(url: HttpUrl) = listOf(forum, ai).any { sameOrigin(url, it.toHttpUrl()) }

    private val fileClient by lazy { client.newBuilder().cookieJar(CookieJar.NO_COOKIES).build() }

    private suspend fun <T> execute(
        request: Request,
        transport: OkHttpClient = client,
        read: (Response) -> T,
    ): T = suspendCancellableCoroutine { cont ->
        val call = transport.newCall(request)
        cont.invokeOnCancellation { call.cancel() }
        call.enqueue(
            object : Callback {
                override fun onFailure(call: Call, e: java.io.IOException) {
                    cont.resumeWithException(e)
                }

                override fun onResponse(call: Call, response: Response) {
                    try {
                        val result =
                            response.use { r ->
                                if (!r.isSuccessful && !r.isRedirect) {
                                    val info =
                                        runCatching { J(r.peekBody(4096).string()) }.getOrNull()
                                    val detail =
                                        info
                                            ?.list("errors")
                                            ?.firstOrNull()
                                            ?.str("detail")
                                            .orEmpty()
                                            .ifBlank { info?.str("error").orEmpty() }
                                    throw ApiError(
                                        r.code,
                                        detail.take(220).ifBlank {
                                            when (r.code) {
                                                401,
                                                419 -> "请重新登录茶馆"
                                                403 -> "没有执行此操作的权限"
                                                404 -> "内容不存在或已移除"
                                                429 -> "操作过于频繁，请稍后再试"
                                                else -> "请求失败（" + r.code + "）"
                                            }
                                        },
                                    )
                                }
                                read(r)
                            }
                        cont.resume(result)
                    } catch (e: Exception) {
                        cont.resumeWithException(e)
                    }
                }
            }
        )
    }

    private suspend fun request(
        path: String,
        params: Map<String, String>,
        method: String,
        body: RequestBody?,
        story: Boolean,
    ): Request {
        val base = if (story) ai else forum
        val url =
            base
                .toHttpUrl()
                .newBuilder()
                .addPathSegments(path)
                .apply { params.forEach { (k, v) -> addQueryParameter(k, v) } }
                .build()
        val b = Request.Builder().url(url).method(method, body).header("Accept", "application/json")
        if (story) b.header("X-Wiki-AI", "1")
        if (method != "GET") {
            b.header("Origin", base)
            if (!story) {
                val csrf =
                    execute(Request.Builder().url(forum + "/api?include=actor").build()) {
                        it.header("X-CSRF-Token")
                    }
                b.header("X-CSRF-Token", csrf ?: throw ApiError(419, "无法获取茶馆会话"))
            }
        }
        return b.build()
    }

    suspend fun fetch(
        path: String,
        params: Map<String, String> = emptyMap(),
        body: J? = null,
        method: String = if (body == null) "GET" else "POST",
        story: Boolean = false,
    ): J {
        val req =
            request(
                path,
                params,
                method,
                body?.toString()?.toRequestBody("application/json".toMediaType()),
                story,
            )
        return execute(req) { r ->
            if (r.isRedirect) throw ApiError(r.code, "请重新登录茶馆")
            val text = r.body?.string().orEmpty()
            if (text.isBlank() && method != "GET") J()
            else if (text.trimStart().startsWith("[")) json("data" to JSONArray(text)) else J(text)
        }
    }

    suspend fun patch(type: String, id: String, attrs: J, relations: J = J()): J {
        val data = row(type, attrs, relations)
        data.obj("data").put("id", id)
        return fetch("api/$type/$id", body = data, method = "PATCH")
    }

    suspend fun login(name: String, password: String) {
        try {
            fetch(
                "login",
                body = json("identification" to name, "password" to password, "remember" to true),
            )
        } catch (e: ApiError) {
            if (e.status == 401) throw ApiError(401, "账号或密码不正确")
            throw e
        }
    }

    suspend fun logout() {
        if (jar.loadForRequest(ai.toHttpUrl()).any { it.name == "wiki_ai_session" }) {
            try {
                fetch("auth/logout", body = J(), story = true)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {}
        }
        val req =
            request(
                "logout",
                emptyMap(),
                "POST",
                "{}".toRequestBody("application/json".toMediaType()),
                false,
            )
        execute(req) { response ->
            require(response.isSuccessful || response.isRedirect) { "退出登录失败" }
        }
    }

    suspend fun connect(): J {
        val me = fetch("api/me", story = true)
        if (me.yes("logged_in")) return me
        var url = (ai + "/login/start").toHttpUrl()
        for (i in 0..7) {
            require(trusted(url)) { "登录跳转地址无效" }
            val next =
                execute(Request.Builder().url(url).build()) {
                    if (it.isRedirect) it.header("Location") else null
                } ?: break
            url = url.resolve(next) ?: throw ApiError(400, "登录跳转失败")
        }
        return fetch("api/me", story = true).also {
            require(it.yes("logged_in")) { "请检查学生认证状态并重试" }
        }
    }

    suspend fun stream(payload: J, receive: (J) -> Unit) {
        val req =
            request(
                    "api/chat",
                    emptyMap(),
                    "POST",
                    payload.toString().toRequestBody("application/json".toMediaType()),
                    true,
                )
                .newBuilder()
                .header("Accept", "text/event-stream")
                .build()
        execute(req) { r ->
            val type = r.body?.contentType()
            if (!r.isSuccessful || type?.type != "text" || type.subtype != "event-stream")
                throw ApiError(r.code, "未收到说书人回复，请重新连接")
            val source = r.body?.source() ?: throw ApiError(500, "未收到回答")
            while (true) {
                val line = source.readUtf8Line() ?: throw ApiError(500, "回答中断，可从历史对话查看")
                if (!line.startsWith("data:")) continue
                val event = J(line.drop(5).trim())
                if (event.str("type") == "error") {
                    val count = event.optInt("discard_chars")
                    if (count > 0) receive(json("type" to "discard", "chars" to count))
                    throw ApiError(400, event.str("error").ifBlank { "说书人未完成回答" })
                }
                receive(event)
                if (event.str("type") == "done") break
            }
        }
    }

    suspend fun upload(
        context: Context,
        uri: Uri,
        story: Boolean = false,
        avatar: String? = null,
        path: String? = null,
        field: String? = null,
        shared: Boolean = false,
    ): J =
        withContext(Dispatchers.IO) {
            val cr = context.contentResolver
            val title =
                cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                } ?: "file"
            val limit = (if (story) 10 else 32) * 1024 * 1024
            val bytes =
                cr.openInputStream(uri)?.use { input ->
                    val result = java.io.ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        require(result.size() + n <= limit) { "文件太大" }
                        result.write(buf, 0, n)
                    }
                    result.toByteArray()
                } ?: throw ApiError(400, "无法读取文件")
            if (story)
                return@withContext fetch(
                        "api/upload",
                        body =
                            json(
                                "filename" to title,
                                "data_base64" to Base64.encodeToString(bytes, Base64.NO_WRAP),
                            ),
                        story = true,
                    )
                    .obj("attachment")
            val body =
                MultipartBody.Builder()
                    .setType(MultipartBody.FORM)
                    .apply { if (shared) addFormDataPart("options[shared]", "true") }
                    .addFormDataPart(
                        field ?: if (avatar == null) "files[]" else "avatar",
                        title,
                        bytes.toRequestBody(
                            (cr.getType(uri) ?: "application/octet-stream").toMediaType()
                        ),
                    )
                    .build()
            val req =
                request(
                    path ?: if (avatar == null) "api/fof/upload" else "api/users/$avatar/avatar",
                    emptyMap(),
                    "POST",
                    body,
                    false,
                )
            execute(req) {
                require(it.isSuccessful)
                J(it.body!!.string().ifBlank { "{}" })
            }
        }

    suspend fun download(id: String): java.io.InputStream {
        val req = request("api/attachments/" + id, emptyMap(), "GET", null, true)
        return execute(req) { response ->
            require(response.isSuccessful) { "下载失败" }
            response.body!!.bytes().inputStream()
        }
    }

    suspend fun saveFile(ctx: Context, dest: Uri, uuid: String, post: String) {
        require(uuid.matches(Regex("[A-Za-z0-9_-]{1,120}"))) { "文件编号无效" }
        val suffix =
            if (post.isBlank()) ""
            else {
                val csrf =
                    execute(Request.Builder().url("$forum/api?include=actor").build()) {
                        it.header("X-CSRF-Token")
                    } ?: throw ApiError(419, "请重新登录")
                "/" + post.toLong() + "/" + csrf
            }
        val req = request("api/fof/download/$uuid$suffix", emptyMap(), "GET", null, false)
        copyForumFile(req) {
            ctx.contentResolver.openOutputStream(dest) ?: throw ApiError(400, "无法写入所选文件")
        }
    }

    internal suspend fun copyForumFile(initial: Request, output: () -> java.io.OutputStream) {
        val base = forum.toHttpUrl()
        require(sameOrigin(initial.url, base)) { "附件地址无效" }
        var request = initial
        var external = false
        repeat(6) {
            val next =
                execute(request, if (external) fileClient else client) { response ->
                    if (response.isRedirect) {
                        val target =
                            response.header("Location")?.let { response.request.url.resolve(it) }
                                ?: throw ApiError(response.code, "附件下载跳转失败")
                        val local = sameOrigin(target, base)
                        require(
                            (local || target.scheme == "https" && target.port == 443) &&
                                target.username.isEmpty() &&
                                target.password.isEmpty()
                        ) {
                            "附件下载地址不安全"
                        }
                        require(
                            !local ||
                                target.encodedPath.startsWith("/assets/") ||
                                target.encodedPath.startsWith("/storage/") ||
                                target.encodedPath.startsWith("/api/fof/download/")
                        ) {
                            "附件下载地址无效"
                        }
                        target
                    } else {
                        require(response.code == 200) { "下载未完成" }
                        val body = response.body ?: throw ApiError(500, "未收到附件")
                        require(
                            body.contentType()?.let { it.type == "text" && it.subtype == "html" } !=
                                true
                        ) {
                            "未收到附件，请重新登录后重试"
                        }
                        output().use { body.byteStream().copyTo(it) }
                        null
                    }
                } ?: return
            external = external || !sameOrigin(next, base)
            request = Request.Builder().url(next).build()
        }
        throw ApiError(400, "附件下载跳转次数过多")
    }

    suspend fun sitemap(): String =
        execute(Request.Builder().url("$forum/sitemap.xml").build()) { response ->
            val xml = response.body!!.string()
            require(xml.contains("<urlset") || xml.contains("<sitemapindex")) { "无法读取站点地图" }
            "站点地图条目数 " + Regex("<loc>").findAll(xml).count()
        }

    suspend fun admin(): J {
        val req = Request.Builder().url("$forum/admin").header("Accept", "text/html").build()
        return execute(req) { res ->
            val source =
                Jsoup.parse(res.body!!.string())
                    .selectFirst("script#flarum-json-payload[type=application/json]")
                    ?.data()
            require(!source.isNullOrBlank()) { "管理会话失效，请重新登录" }
            val root = J(source)
            val payload = root.optJSONObject("payload") ?: root
            require(
                payload.has("settings") && payload.has("permissions") && payload.has("extensions")
            ) {
                "未能读取管理设置"
            }
            payload
        }
    }

    suspend fun mailAction(token: String, password: String?) {
        require(Regex("[A-Za-z0-9_-]{1,180}").matches(token)) { "请检查邮件链接" }
        val req =
            request(
                if (password == null) "confirm/$token" else "reset",
                emptyMap(),
                "POST",
                FormBody.Builder().build(),
                false,
            )
        val body =
            FormBody.Builder()
                .add("csrfToken", req.header("X-CSRF-Token")!!)
                .apply {
                    if (password != null)
                        add("passwordToken", token)
                            .add("password", password)
                            .add("password_confirmation", password)
                }
                .build()
        execute(req.newBuilder().post(body).build()) { r ->
            val target = r.header("Location")?.let { r.request.url.resolve(it) }
            require(
                r.isRedirect &&
                    target != null &&
                    target.host == forum.toHttpUrl().host &&
                    target.encodedPath in listOf("/", "/all")
            ) {
                "邮件链接无效或已过期"
            }
        }
    }

    suspend fun textbook(context: Context, uri: Uri, subject: String, volume: String) =
        withContext(Dispatchers.IO) {
            val file = java.io.File.createTempFile("book-", ".pdf", context.cacheDir)
            try {
                context.contentResolver.openInputStream(uri)!!.use { input ->
                    file.outputStream().use { out ->
                        val buf = ByteArray(65536)
                        var count = 0L
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            count += n
                            require(count <= 200L * 1024 * 1024) { "文件超过 200 MB" }
                            out.write(buf, 0, n)
                        }
                    }
                }
                val header = ByteArray(5)
                java.io.DataInputStream(file.inputStream()).use { it.readFully(header) }
                require(String(header) == "%PDF-") { "请选择 PDF 课本" }
                val ticket =
                    fetch("api/upload-token", body = json("purpose" to "textbook"), story = true)
                val url = ticket.str("upload_url")
                val token = ticket.str("token")
                require(
                    url == "https://cdn.wflswiki.com:20081/api/textbook-upload" &&
                        token.matches(Regex("[A-Za-z0-9_.-]{1,4096}"))
                ) {
                    "上传地址或凭证无效"
                }
                val part =
                    object : RequestBody() {
                        override fun contentLength() = file.length()

                        override fun contentType() = "application/pdf".toMediaType()

                        override fun writeTo(sink: okio.BufferedSink) {
                            file.inputStream().use { it.copyTo(sink.outputStream()) }
                        }
                    }
                val body =
                    MultipartBody.Builder()
                        .setType(MultipartBody.FORM)
                        .addFormDataPart("subject", subject)
                        .addFormDataPart("volume", volume)
                        .addFormDataPart("file", "textbook.pdf", part)
                        .build()
                val req =
                    Request.Builder()
                        .url(url)
                        .header("Authorization", "Bearer $token")
                        .post(body)
                        .build()
                execute(req) { require(it.isSuccessful) { "课本上传失败" } }
            } finally {
                file.delete()
            }
        }
}
