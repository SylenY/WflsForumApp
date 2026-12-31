package com.wflswiki.teahouse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import okhttp3.*
import org.json.JSONArray
import org.json.JSONObject as J

private val notificationLabels =
    mapOf(
        "discussionRenamed" to "更改了讨论标题",
        "postLiked" to "赞了你的帖子",
        "postMentioned" to "回复了你的帖子",
        "userMentioned" to "提到了你",
        "newPost" to "回复了关注的讨论",
        "discussionLocked" to "更改了锁定状态",
        "wflsVerificationSubmitted" to "提交了学生认证",
        "postUpvoted" to "赞同你的帖子",
        "postDownvoted" to "反对你的帖子",
    )

@Composable
fun Messages(s: Session) {
    if (!s.signed) return Gate(s)
    val alerts = s.inbox == 1
    LaunchedEffect(alerts, s.events.alerts, s.events.messages) {
        if (alerts) s.events.newAlerts = false else s.events.newMessages = false
    }
    val path = if (alerts) "notifications" else "dialogs"
    var clear by remember { mutableStateOf(false) }
    var refresh by remember(path) { mutableIntStateOf(0) }
    val query =
        if (alerts) emptyMap()
        else mapOf("include" to "lastMessage.user,users", "sort" to "-lastMessageAt")
    Column {
        Row(
            Modifier.padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            listOf("私信", "通知").forEachIndexed { i, title ->
                FilterChip(
                    s.inbox == i,
                    { s.inbox = i },
                    {
                        BadgedBox(
                            badge = {
                                if (if (i == 0) s.events.newMessages else s.events.newAlerts)
                                    Badge()
                            }
                        ) {
                            Text(title)
                        }
                    },
                )
            }
            Spacer(Modifier.weight(1f))
            Tool(Icons.Default.Refresh, "刷新") { refresh++ }
            More(
                buildMap<String, () -> Unit> {
                    put("全部已读") {
                        s.act {
                            s.api.fetch("api/$path/read", body = J())
                            refresh++
                        }
                    }
                    if (alerts) put("清空通知") { clear = true }
                }
            )
        }
        key(path) {
            Pages(
                s,
                path,
                query,
                refresh + if (alerts) s.events.alerts else s.events.messages,
                if (alerts) "暂无通知" else "暂无私信",
            ) { r ->
                if (alerts) NotificationCard(s, r) else DialogCard(s, r)
            }
        }
    }
    if (clear)
        Confirm("清空全部通知？", { clear = false }) {
            s.act {
                s.api.fetch("api/notifications", method = "DELETE")
                refresh++
            }
        }
}

@Composable
private fun DialogCard(s: Session, r: Record) {
    val users = r.doc.related(r.item, "users").filter { it.id != s.user.id }
    val title = r.a.str("title").ifBlank { users.joinToString("、") { it.name }.ifBlank { "私信" } }
    val last = r.doc.single(r.item, "lastMessage")
    val count = r.a.optInt("unreadCount")
    Panel(
        Modifier.clip(RoundedCornerShape(18.dp)).clickable { s.push(Page("room", title, r.id, r)) }
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Avatar(users.firstOrNull() ?: J(), 46)
            Column(Modifier.weight(1f)) {
                Text(
                    title,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    plain(last.a.str("contentHtml")),
                    color = Muted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Column(horizontalAlignment = Alignment.End) {
                Text(stamp(r.a.str("lastMessageAt")), color = Muted, fontSize = 12.sp)
                if (count > 0) Badge { Text(count.toString()) }
            }
        }
    }
}

@Composable
private fun NotificationCard(s: Session, r: Record) {
    val from = r.doc.single(r.item, "fromUser")
    val subject = r.doc.single(r.item, "subject")
    val topic =
        if (subject.str("type") == "discussions") subject else r.doc.single(subject, "discussion")
    val kind = r.a.str("contentType")
    var seen by remember(r) { mutableStateOf(r.a.yes("isRead")) }
    Panel(
        Modifier.clip(RoundedCornerShape(18.dp)).clickable {
            s.act {
                if (!seen) {
                    s.api.patch("notifications", r.id, json("isRead" to true))
                    seen = true
                }
                if (topic.id.isNotEmpty()) s.thread(topic.id, near = subject.a.str("number"))
                else if (
                    kind == "wflsVerificationSubmitted" &&
                        s.permissions.yes("canModerateVerification")
                )
                    s.push(Page("reviews", "审核学生认证"))
            }
        }
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Avatar(from)
            Column(Modifier.weight(1f)) {
                Text(
                    from.name + " · " + (notificationLabels[kind] ?: kind),
                    fontWeight = if (seen) FontWeight.Normal else FontWeight.Bold,
                )
                if (topic.id.isNotEmpty()) Text(topic.a.str("title"), maxLines = 2, color = Muted)
                Text(stamp(r.a.str("createdAt")), fontSize = 12.sp, color = Muted)
            }
            if (!seen) Badge()
        }
    }
}

fun messagePayload(dialog: String, recipient: String, text: String): J {
    val attrs = json("content" to text.trim())
    val links = J()
    if (dialog.isNotBlank()) links.put("dialog", one("dialogs", dialog))
    else {
        require(recipient.isNotBlank()) { "请选择收件人" }
        attrs.put("users", JSONArray().put(json("id" to recipient)))
    }
    return row("dialog-messages", attrs, links)
}

// Descending order matches both the server and the reverse-layout chat list.
data class Timeline(val rows: List<Record> = emptyList(), val next: Map<String, String>? = null) {
    fun merge(doc: Doc, older: Boolean): Timeline {
        val incoming = doc.rows.filter { it.id.isNotBlank() }.map { Record(it, doc) }
        val first = incoming.minOfOrNull { it.a.optLong("number") } ?: 0L
        val keep =
            when {
                older -> rows
                doc.next != null && incoming.any { a -> rows.any { it.id == a.id } } ->
                    rows.filter { it.a.optLong("number") < first }
                else -> emptyList()
            }
        val all =
            (incoming + keep).distinctBy { it.id }.sortedByDescending { it.a.optLong("number") }
        val cursor =
            when {
                incoming.isEmpty() || older && doc.next == next -> null
                !older && keep.isNotEmpty() -> next
                else -> doc.next
            }
        return Timeline(
            all,
            if (cursor?.containsKey("page[offset]") == true)
                cursor + ("page[offset]" to all.size.toString())
            else cursor,
        )
    }
}

@Composable
fun Room(s: Session, p: Page) {
    var id by rememberSaveable { mutableStateOf(p.id) }
    var draft by rememberSaveable { mutableStateOf("") }
    var timeline by remember { mutableStateOf(Timeline()) }
    var allowed by remember {
        mutableStateOf(id.isBlank() || p.row?.a?.yes("canSendMessage") == true)
    }
    var refresh by remember { mutableIntStateOf(0) }
    var older by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf("") }
    var remove by remember { mutableStateOf("") }
    var unread by remember { mutableStateOf(false) }
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val events = s.events
    val api = s.api
    fun load(previous: Boolean = false) {
        older = previous
        refresh++
    }
    LaunchedEffect(events.messages) { if (events.messages > 0) load() }
    LaunchedEffect(id, refresh) {
        if (id.isBlank()) return@LaunchedEffect
        loading = true
        failure = ""
        try {
            val query = mapOf("filter[dialog]" to id, "sort" to "-number", "include" to "user")
            val doc =
                Doc(
                    api.fetch(
                        "api/dialog-messages",
                        query + if (older) timeline.next.orEmpty() else emptyMap(),
                    )
                )
            val before = timeline.rows.firstOrNull()?.id
            timeline = timeline.merge(doc, older)
            val last = timeline.rows.firstOrNull()
            if (!older && before != last?.id) {
                if (
                    before == null || list.firstVisibleItemIndex == 0 || last?.user?.id == s.user.id
                ) {
                    list.requestScrollToItem(0)
                    unread = false
                } else unread = true
            }
            val info = api.fetch("api/dialogs/$id", mapOf("include" to "users")).obj("data").a
            allowed = info.yes("canSendMessage")
            if (!older && last != null && info.optInt("unreadCount") > 0)
                api.patch("dialogs", id, json("lastReadMessageId" to last.id.toLong()))
        } catch (e: Exception) {
            if (isActive) failure = e.notice()
        } finally {
            loading = false
        }
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        if (failure.isNotBlank()) Hint(failure, "重试") { load(older) }
        if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (id.isNotBlank())
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (events.typing) "对方正在输入…" else if (events.connected) "实时接收中" else "私信",
                    color = Muted,
                    fontSize = 12.sp,
                )
                Tool(Icons.Default.Refresh, "刷新私信") { load() }
            }
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth(),
            list,
            reverseLayout = true,
            contentPadding = PaddingValues(14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.Bottom),
        ) {
            items(timeline.rows, key = { it.id }) { m ->
                val mine = m.user.id == s.user.id
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start,
                ) {
                    if (!mine) {
                        Avatar(m.user, 32)
                        Spacer(Modifier.width(8.dp))
                    }
                    Column(
                        Modifier.widthIn(max = 480.dp).fillMaxWidth(.84f),
                        horizontalAlignment = if (mine) Alignment.End else Alignment.Start,
                    ) {
                        if (!mine) Text(m.user.name, fontSize = 12.sp, color = Muted)
                        Surface(
                            shape =
                                RoundedCornerShape(
                                    16.dp,
                                    if (mine) 4.dp else 16.dp,
                                    16.dp,
                                    if (mine) 16.dp else 4.dp,
                                ),
                            color = if (mine) MaterialTheme.colorScheme.primaryContainer else Paper,
                        ) {
                            SelectionContainer {
                                Text(
                                    plain(m.a.str("contentHtml")),
                                    Modifier.padding(12.dp),
                                    lineHeight = 23.sp,
                                )
                            }
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(stamp(m.a.str("createdAt")), fontSize = 11.sp, color = Muted)
                            if (m.a.yes("canDelete")) More(mapOf("删除私信" to { remove = m.id }))
                        }
                    }
                }
            }
            if (timeline.next != null && !loading) item { Hint("", "查看更早消息") { load(true) } }
            if (timeline.rows.isEmpty() && !loading && failure.isEmpty())
                item { Hint("给「" + p.title + "」发第一条私信") }
        }
        if (unread)
            TextButton({
                scope.launch {
                    list.requestScrollToItem(0)
                    unread = false
                }
            }) {
                Text("查看新消息 ↓")
            }
        if (allowed)
            InputBar(
                draft,
                "输入私信…",
                {
                    draft = it
                    if (it.isNotBlank()) events.typed()
                },
                draft.isNotBlank() && !s.busy,
                {
                    val text = draft
                    s.act {
                        val data =
                            api.fetch(
                                    "api/dialog-messages",
                                    mapOf("include" to "dialog"),
                                    body = messagePayload(id, p.extra, text),
                                )
                                .obj("data")
                        id = data.rel("dialog").obj("data").id.ifBlank { id }
                        if (draft == text) draft = ""
                        if (id.isEmpty()) {
                            s.notice = "已发送，请从消息列表查看"
                            if (s.page == p) s.back()
                        } else load()
                    }
                },
            )
        else Hint("此会话暂时无法回复")
    }
    if (remove.isNotBlank()) {
        val target = remove
        Confirm("删除这条私信？", { remove = "" }) {
            s.act {
                api.fetch("api/dialog-messages/$target", method = "DELETE")
                timeline = timeline.copy(rows = timeline.rows.filterNot { it.id == target })
                load()
            }
        }
    }
    DisposableEffect(id) {
        events.room = id
        onDispose { events.room = "" }
    }
}

class InboxEvents {
    var newMessages by mutableStateOf(false)
    var newAlerts by mutableStateOf(false)
    var messages by mutableIntStateOf(0)
    var alerts by mutableIntStateOf(0)
    var room by mutableStateOf("")
    var connected by mutableStateOf(false)
    var typing by mutableStateOf(false)
    val activity = mutableStateMapOf<String, Int>()
    val typingTopics = mutableStateMapOf<String, Boolean>()
    var writer by mutableStateOf("")
    private var topicSocket: WebSocket? = null
    private var outbound: WebSocket? = null
    private var lastTyped = 0L

    fun typed(topic: String = "") {
        val now = System.currentTimeMillis()
        if (now - lastTyped < 2000) return
        val socket = (if (topic.isEmpty()) outbound else topicSocket) ?: return
        val channel =
            if (topic.isEmpty()) "private-privateMessageTyping=$room" else "private-typing=$topic"
        socket.send(
            json("event" to "client-typing", "channel" to channel, "data" to json("time" to now))
                .toString()
        )
        lastTyped = now
    }

    suspend fun listen(
        api: Api,
        attrs: J,
        user: String,
        dialog: String,
        topic: String,
        named: Boolean,
    ) {
        val key = attrs.str("websocket.key")
        if (
            !attrs.yes("websocket.secure") ||
                attrs.yes("websocket.disallow_connection") ||
                attrs.str("websocket.host") != "forum.wflswiki.com" ||
                attrs.str("websocket.port") !in listOf("", "443") ||
                !Regex("[A-Za-z0-9_-]{1,128}").matches(key)
        ) {
            while (true) {
                delay(15000)
                messages++
                alerts++
            }
        }
        val req =
            Request.Builder()
                .url(
                    "wss://forum.wflswiki.com/app/$key?protocol=7&client=android&version=1.0&flash=false"
                )
                .header("Origin", FORUM)
                .build()
        var pause = 2000L
        while (currentCoroutineContext().isActive) {
            try {
                session(
                    api,
                    req,
                    "private-user=$user",
                    dialog,
                    topic,
                    named,
                    attrs.ids("flarum-realtime.index-typing-tags"),
                ) {
                    pause = 2000L
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Refresh the inbox while reconnecting after a transport or authorization error.
            }
            messages++
            alerts++
            delay(pause)
            pause = (pause * 2).coerceAtMost(15000L)
        }
    }

    private suspend fun session(
        api: Api,
        req: Request,
        userChannel: String,
        dialog: String,
        topic: String,
        named: Boolean,
        tags: Set<String>,
        ready: () -> Unit,
    ) = coroutineScope {
        val events = Channel<String>(128)
        val ws =
            api.client.newWebSocket(
                req,
                object : WebSocketListener() {
                    override fun onMessage(webSocket: WebSocket, text: String) {
                        if (!events.trySend(text).isSuccess) events.close()
                    }

                    override fun onFailure(
                        webSocket: WebSocket,
                        t: Throwable,
                        response: Response?,
                    ) {
                        events.close()
                    }

                    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                        events.close()
                    }
                },
            )
        val typingChannel = "private-privateMessageTyping=$dialog"
        val topicChannel = "private-typing=$topic"
        val namedChannel = "private-typingIdentified=$topic"
        val expirations = mutableMapOf<String, Job>()
        fun expire(key: String, block: () -> Unit) {
            expirations.remove(key)?.cancel()
            expirations[key] = launch {
                delay(7000)
                block()
                expirations.remove(key)
            }
        }
        var expiry: Job? = null
        suspend fun subscribe(channel: String, socket: String) {
            val auth =
                api.fetch(
                        "api/websocket/auth",
                        body = json("socket_id" to socket, "channel_name" to channel),
                    )
                    .str("auth")
            require(auth.isNotBlank())
            ws.send(
                json(
                        "event" to "pusher:subscribe",
                        "data" to json("channel" to channel, "auth" to auth),
                    )
                    .toString()
            )
        }
        val heartbeat = launch {
            while (isActive) {
                delay(25000)
                if (!ws.send(json("event" to "pusher:ping", "data" to J()).toString())) break
            }
        }
        try {
            while (isActive) {
                val raw =
                    withTimeoutOrNull(if (connected) 150000L else 20000L) {
                        events.receiveCatching().getOrNull()
                    } ?: break
                val frame = J(raw)
                val channel = frame.str("channel")
                val data =
                    if (frame.opt("data") is String)
                        runCatching { J(frame.str("data")) }.getOrElse { J() }
                    else frame.obj("data")
                when (frame.str("event")) {
                    "pusher:connection_established" -> {
                        val socket = data.str("socket_id")
                        subscribe(userChannel, socket)
                        ws.send(
                            json(
                                    "event" to "pusher:subscribe",
                                    "data" to json("channel" to "public-index-typing"),
                                )
                                .toString()
                        )
                        if (topic.isNotBlank()) {
                            runCatching { subscribe(topicChannel, socket) }
                            if (named) runCatching { subscribe(namedChannel, socket) }
                        }
                        for (t in tags) runCatching {
                            subscribe("private-index-typing-tag=$t", socket)
                        }
                        if (dialog.isNotBlank()) runCatching { subscribe(typingChannel, socket) }
                    }
                    "pusher_internal:subscription_succeeded" ->
                        when (channel) {
                            userChannel -> {
                                connected = true
                                ready()
                            }
                            typingChannel -> outbound = ws
                            topicChannel -> topicSocket = ws
                        }
                    "pusher:ping" ->
                        ws.send(json("event" to "pusher:pong", "data" to J()).toString())
                    "pusher:error" -> break
                    "notification" ->
                        if (channel == userChannel) {
                            newAlerts = true
                            alerts++
                        }
                    """Flarum\Messages\DialogMessage\Event\Created""" ->
                        if (channel == userChannel) {
                            newMessages = true
                            messages++
                        }
                    "index-typing" ->
                        if (data.id.isNotBlank()) {
                            if (data.yes("typing")) {
                                typingTopics[data.id] = true
                                expire(data.id) { typingTopics.remove(data.id) }
                            } else typingTopics.remove(data.id)
                        }
                    """Flarum\Post\Event\Posted""",
                    """Flarum\Discussion\Event\Started""",
                    "discussionRenamed",
                    "revisedEvent",
                    "postRestored",
                    "postHidden",
                    "postDeleted",
                    "likesMutation",
                    "voted",
                    "discussionLocked",
                    "discussionStickied" -> {
                        val row = data.obj("data")
                        val id =
                            if (row.str("type") == "discussions") row.id
                            else row.rel("discussion").obj("data").id
                        if (id.isNotBlank()) activity[id] = (activity[id] ?: 0) + 1
                    }
                    "client-typing" ->
                        if (channel == topicChannel || channel == namedChannel) {
                            if (named && data.str("userId") != userChannel.substringAfter('=')) {
                                writer =
                                    data
                                        .str("displayName")
                                        .ifBlank { data.str("username") }
                                        .ifBlank { writer.ifBlank { "茶友" } }
                                expire("writer") { writer = "" }
                            }
                        } else if (channel == typingChannel) {
                            typing = true
                            expiry?.cancel()
                            expiry = launch {
                                delay(4000)
                                typing = false
                            }
                        }
                }
            }
        } finally {
            heartbeat.cancel()
            expirations.values.forEach { it.cancel() }
            typingTopics.clear()
            writer = ""
            topicSocket = null
            expiry?.cancel()
            typing = false
            connected = false
            outbound = null
            ws.cancel()
            events.cancel()
        }
    }
}

@Composable
fun Listen(s: Session) {
    val owner = LocalLifecycleOwner.current
    val api = s.api
    val user = s.user.id
    val attrs = s.permissions
    val events = s.events
    val dialog = events.room
    if (user.isBlank()) return
    val page = s.page
    val topic = if (page?.kind in listOf("reply", "thread")) page?.id.orEmpty() else ""
    val named = page?.row?.a?.yes("canViewWhoTypes") == true
    LaunchedEffect(owner, api, user, attrs, dialog, topic, named) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            events.listen(api, attrs, user, dialog, topic, named)
        }
    }
}
