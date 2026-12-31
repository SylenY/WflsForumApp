package com.wflswiki.teahouse

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import coil.compose.AsyncImage
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.*
import org.json.JSONObject as J

val Ink
    @Composable get() = MaterialTheme.colorScheme.primary
val Muted
    @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant
val Paper
    @Composable get() = MaterialTheme.colorScheme.surface
val Tea = Color(0xff046b68)
private val light =
    lightColorScheme(
        primary = Tea,
        onPrimary = Color.White,
        primaryContainer = Color(0xffc6eee6),
        onPrimaryContainer = Color(0xff004e47),
        secondaryContainer = Color(0xffc6eee6),
        onSecondaryContainer = Tea,
        background = Color(0xfff4f6f4),
        surface = Color.White,
        surfaceVariant = Color(0xffe9f0ed),
        onSurfaceVariant = Color(0xff50645f),
    )
private val dark =
    darkColorScheme(
        primary = Color(0xff7ddaca),
        primaryContainer = Color(0xff094c47),
        secondaryContainer = Color(0xff0c534d),
        onSecondaryContainer = Color(0xffbcf6e8),
        background = Color(0xff101514),
        surface = Color(0xff1b2221),
    )

fun stamp(s: String): String =
    runCatching {
            val t = OffsetDateTime.parse(s).atZoneSameInstant(ZoneId.systemDefault())
            t.format(
                DateTimeFormatter.ofPattern(
                    if (t.toLocalDate() == java.time.LocalDate.now()) "HH:mm" else "M月d日 HH:mm"
                )
            )
        }
        .getOrDefault("")

data class Page(
    val kind: String,
    val title: String,
    val id: String = "",
    val row: Record? = null,
    val extra: String = "",
    val key: String = java.util.UUID.randomUUID().toString(),
)

class Session @JvmOverloads constructor(app: Application, initial: Api? = null) :
    AndroidViewModel(app) {
    private val store = Remember(app)
    private val persistSession = initial == null
    var events by mutableStateOf(InboxEvents())
        private set

    var api by mutableStateOf(initial ?: Api())
        private set

    var user by mutableStateOf(J())
        private set

    var permissions by mutableStateOf(J())
        private set

    var boards by mutableStateOf(listOf<J>())
        private set

    var ready by mutableStateOf(false)
    var busy by mutableStateOf(false)
    var notice by mutableStateOf("")
    var tab by mutableIntStateOf(0)
    var inbox by mutableIntStateOf(0)
    var revision by mutableIntStateOf(0)
    var theme by mutableStateOf("auto")
    val stack = mutableStateListOf<Page>()
    val feed = FeedStore()
    var chat by mutableStateOf(StoryState())
        private set

    val signed
        get() = user.id.isNotEmpty()

    val page
        get() = stack.lastOrNull()

    fun push(p: Page) {
        stack.add(p)
    }

    fun login() = push(Page("login", "登录茶馆"))

    fun back() {
        if (stack.isNotEmpty()) stack.removeAt(stack.lastIndex)
    }

    fun change() {
        feed.clear()
        revision++
    }

    fun act(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                notice = e.notice()
            } finally {
                busy = false
            }
        }
    }

    init {
        viewModelScope.launch {
            api = initial ?: Api(withContext(Dispatchers.IO) { store.load() })
            try {
                restore(api)
            } catch (e: Exception) {
                notice = e.notice()
            } finally {
                ready = true
            }
        }
    }

    fun freshClient() = Api(forum = api.forum, ai = api.ai)

    suspend fun restore(client: Api) {
        val doc = Doc(client.fetch("api", mapOf("include" to "actor")))
        val actor = doc.single(doc.data, "actor")
        if (client !== api) require(actor.id.isNotEmpty()) { "未能登录，请确认账号已激活" }
        val reveal = "wflsRevealAnonymousAuthors"
        if (
            user.a.obj("preferences").yes(reveal) != actor.a.obj("preferences").yes(reveal) ||
                permissions.yes("canRevealAnonymousAuthors") !=
                    doc.data.a.yes("canRevealAnonymousAuthors")
        ) {
            change()
            if (ready) stack.clear()
        }
        if (
            client !== api ||
                user.id != actor.id ||
                actor.a.yes("wflsVerified") != user.a.yes("wflsVerified") ||
                actor.a.yes("isAdmin") != user.a.yes("isAdmin")
        ) {
            feed.reset()
            chat.stop()
            chat = StoryState()
            events = InboxEvents()
            if (ready) stack.clear()
            change()
        }
        events.newMessages = actor.a.optInt("unreadDialogCount") > 0
        events.newAlerts = actor.a.optInt("unreadNotificationCount") > 0
        api = client
        user = actor
        permissions = doc.data.a
        theme = actor.a.obj("preferences").str("colorScheme")
        if (persistSession) {
            val cookie = client.remember()
            withContext(Dispatchers.IO) {
                if (actor.id.isNotEmpty() && cookie != null) store.save(cookie) else store.clear()
            }
        }
        boards =
            try {
                client.fetch("api/tags").list("data").sortedBy { it.a.optInt("position", 9999) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                notice = e.notice()
                emptyList()
            }
    }

    fun logout() {
        if (busy) {
            notice = "请等待当前操作完成"
            return
        }
        val old = api
        feed.reset()
        chat.stop()
        chat = StoryState()
        api = freshClient()
        user = J()
        permissions = J()
        boards = emptyList()
        events = InboxEvents()
        if (persistSession) store.clear()
        stack.clear()
        tab = 0
        inbox = 0
        theme = "auto"
        change()
        viewModelScope.launch { runCatching { old.logout() } }
        act { restore(api) }
    }

    fun thread(id: String, title: String = "讨论详情", rec: Record? = null, near: String = "") =
        push(Page("thread", title, id, rec, near))

    fun open(url: String) {
        val u = Uri.parse(url)
        if (u.scheme != "https" || u.userInfo != null || u.port != -1) return
        val parts = u.pathSegments
        if (
            parts.any {
                it == ".." || it == "." || '/' in it || '\\' in it || it.any(Char::isISOControl)
            }
        )
            return
        if (u.host == Uri.parse(AI).host && parts.firstOrNull() == "admin" && admin) {
            go("storyAdmin", "说书人管理")
            return
        }
        if (u.host == Uri.parse(AI).host) {
            stack.clear()
            tab = 1
            return
        }
        if (u.host == Uri.parse(FORUM).host) {
            val id = parts.getOrNull(1).orEmpty().substringBefore('-')
            when (parts.firstOrNull()) {
                "d" ->
                    if (id.toLongOrNull() != null) thread(id, near = parts.getOrNull(2).orEmpty())
                    else if (parts.size >= 2)
                        go("topicSlug", "讨论详情", parts[1], extra = parts.getOrNull(2).orEmpty())
                    else notice = "讨论链接无效"
                "messages",
                "notifications" -> {
                    stack.clear()
                    tab = 2
                    inbox = if (parts[0] == "notifications") 1 else 0
                }
                "u" ->
                    if (parts.size >= 2)
                        go("member", "茶友资料", parts[1], extra = parts.getOrNull(2).orEmpty())
                "t" -> {
                    stack.clear()
                    tab = 0
                    feed.board = parts.getOrNull(1).orEmpty()
                }
                "users" -> push(Page("users", "茶友名录"))
                "badges" ->
                    if (parts.size > 1) go("badgeSlug", "获得者", parts[1])
                    else push(Page("badges", "徽章"))
                "settings" -> if (signed) go("account", "个人资料与偏好") else login()
                "admin" -> if (admin) go("admin", "茶馆管理") else notice = "需要管理员权限"
                "uploads" -> if (signed) go("files", "附件库") else login()
                "confirm",
                "reset" -> go("mailLink", "处理邮件链接", url)
                "rankings" -> go("ranks", "积分排行")
                "polls" ->
                    when (parts.getOrNull(1)) {
                        "groups" ->
                            go(
                                "groupsPoll",
                                "投票组",
                                parts.getOrNull(2)?.toLongOrNull()?.toString().orEmpty(),
                            )
                        "composer" ->
                            if (signed && permissions.yes("canStartGlobalPolls"))
                                go("editPoll", "发起投票")
                            else go("polls", "全站投票")
                        else ->
                            go("polls", "全站投票", parts.last().toLongOrNull()?.toString().orEmpty())
                    }
                null,
                "tags",
                "all",
                "following" -> {
                    stack.clear()
                    tab = 0
                    feed.board = ""
                    feed.following = parts.firstOrNull() == "following"
                }
                "assets",
                "storage" -> go("photo", "查看图片", url)
                "login",
                "signup" ->
                    if (!signed) login()
                    else {
                        stack.clear()
                        tab = 3
                    }
                "flags" -> go("flags", "举报队列")
                "audit" -> go("audit", "审计记录")
                "search" -> {
                    stack.clear()
                    tab = 0
                    feed.reset()
                    feed.search = u.getQueryParameter("q").orEmpty()
                }
                "api" ->
                    if (parts.take(3) == listOf("api", "fof", "download") && parts.size >= 4)
                        go(
                            "download",
                            "附件",
                            parts[3],
                            extra = parts.getOrNull(4)?.toLongOrNull()?.toString().orEmpty(),
                        )
                    else notice = "无法识别附件链接"
                else -> notice = "无法识别此链接"
            }
        } else
            runCatching {
                    getApplication<Application>()
                        .startActivity(
                            Intent(Intent.ACTION_VIEW, u).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                }
                .onFailure { notice = "无法打开此链接" }
    }

    fun sendStory() = chat.send(viewModelScope, api) { notice = it }

    override fun onCleared() {
        chat.stop()
        api.client.dispatcher.cancelAll()
    }
}

class MainActivity : ComponentActivity() {
    private val state: Session by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null && intent.action == Intent.ACTION_VIEW) {
            intent.data
                ?.takeIf {
                    it.host == Uri.parse(FORUM).host && it.pathSegments.firstOrNull() == "d"
                }
                ?.let { state.open(it.toString()) }
        }
        setContent { House(state) }
    }
}

private val labels = listOf("茶馆", "说书人", "消息", "我的")
private val symbols =
    listOf(
        Icons.Default.LocalCafe,
        Icons.Default.AutoStories,
        Icons.Default.Forum,
        Icons.Default.Person,
    )

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun House(s: Session) {
    val darkMode =
        when (s.theme) {
            "dark" -> true
            "light" -> false
            else -> isSystemInDarkTheme()
        }
    MaterialTheme(colorScheme = if (darkMode) dark else light) {
        Listen(s)
        val snack = remember { SnackbarHostState() }
        LaunchedEffect(s.notice) {
            val message = s.notice
            if (message.isNotBlank()) {
                snack.showSnackbar(message)
                if (s.notice == message) s.notice = ""
            }
        }
        val p = s.page
        BackHandler(p != null || s.tab != 0) { if (p != null) s.back() else s.tab = 0 }
        val keyboard = LocalSoftwareKeyboardController.current
        Scaffold(
            modifier = Modifier.imePadding(),
            snackbarHost = { SnackbarHost(snack) },
            topBar = {
                TopAppBar(
                    colors =
                        TopAppBarDefaults.topAppBarColors(
                            containerColor = MaterialTheme.colorScheme.background
                        ),
                    title = {
                        Text(
                            p?.title ?: if (s.tab == 0) "武外茶馆" else labels[s.tab],
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            fontWeight = FontWeight.Bold,
                        )
                    },
                    navigationIcon = {
                        if (p != null) Tool(Icons.Default.ArrowBack, "返回") { s.back() }
                    },
                    actions = {
                        if (p != null && p.kind != "room" && WindowInsets.isImeVisible) {
                            val focus = LocalFocusManager.current
                            Tool(Icons.Default.KeyboardHide, "收起键盘") {
                                focus.clearFocus(force = true)
                                keyboard?.hide()
                            }
                        }
                        if (p == null && s.tab == 0) {
                            Tool(Icons.Default.Refresh, "刷新帖子") { s.change() }
                            Tool(Icons.Default.Edit, "发帖") {
                                if (s.signed) s.push(Page("write", "发起讨论")) else s.login()
                            }
                        }
                        if (p == null && s.tab == 1 && s.signed) {
                            Tool(Icons.Default.History, "历史对话") { s.push(Page("history", "历史对话")) }
                            Tool(Icons.Default.Add, "新对话") { s.chat.reset() }
                        }
                        if (
                            p == null && s.tab == 2 && s.signed && s.user.a.yes("canSendAnyMessage")
                        )
                            Tool(Icons.Default.PersonSearch, "新私信") {
                                s.push(Page("users", "选择茶友"))
                            }
                    },
                )
            },
            bottomBar = {
                if (p == null && !WindowInsets.isImeVisible) {
                    NavigationBar(containerColor = Paper, tonalElevation = 0.dp) {
                        labels.forEachIndexed { i, label ->
                            NavigationBarItem(
                                s.tab == i,
                                {
                                    keyboard?.hide()
                                    s.tab = i
                                },
                                icon = {
                                    BadgedBox(
                                        badge = {
                                            if (
                                                i == 2 &&
                                                    s.signed &&
                                                    (s.events.newMessages || s.events.newAlerts)
                                            )
                                                Badge()
                                        }
                                    ) {
                                        Icon(symbols[i], null)
                                    }
                                },
                                label = { Text(label) },
                            )
                        }
                    }
                }
            },
        ) { padding ->
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.TopCenter) {
                if (!s.ready) CircularProgressIndicator(Modifier.align(Alignment.Center))
                else
                    key(s.api, s.user.id) {
                        val holder = rememberSaveableStateHolder()
                        val pages = s.stack.map { it.key }
                        var previous by remember { mutableStateOf(listOf<String>()) }
                        LaunchedEffect(pages) {
                            (previous - pages.toSet()).forEach(holder::removeState)
                            previous = pages
                        }
                        Box(Modifier.widthIn(max = 800.dp).fillMaxSize()) {
                            holder.SaveableStateProvider(p?.key ?: labels[s.tab]) {
                                when (p?.kind) {
                                    null ->
                                        when (s.tab) {
                                            0 -> Feed(s)
                                            1 -> Story(s)
                                            2 -> Messages(s)
                                            else -> Profile(s)
                                        }
                                    "thread" -> ThreadScreen(s, p)
                                    "topicSlug" ->
                                        Loaded(
                                            s,
                                            p.id,
                                            {
                                                fetch(
                                                    "api/discussions/" + p.id,
                                                    mapOf("bySlug" to "true"),
                                                )
                                            },
                                        ) { data, _ ->
                                            val topic = data.obj("data")
                                            if (topic.id.isBlank()) Hint("找不到讨论")
                                            else ThreadScreen(s, p.copy(id = topic.id))
                                        }
                                    "badgeSlug" ->
                                        Loaded(
                                            s,
                                            p.id,
                                            {
                                                allRows("badges").firstOrNull {
                                                    it.a.str("slug") == p.id || it.id == p.id
                                                } ?: throw ApiError(404, "找不到徽章")
                                            },
                                        ) { badge, _ ->
                                            Administration(
                                                s,
                                                p.copy(kind = "holders", id = badge.id),
                                            )
                                        }
                                    "write",
                                    "reply",
                                    "edit" -> Editor(s, p)
                                    "login" -> Login(s)
                                    "account",
                                    "verify",
                                    "security" -> Settings(s, p)
                                    "member" -> Member(s, p)
                                    "room" -> Room(s, p)
                                    "history" -> History(s)
                                    "mailLink" -> AccountLink(s, p)
                                    "manage" -> ManageMember(s, p)
                                    "editTags" -> TagPicker(s, p)
                                    "files" -> Files(s, p)
                                    "photo" -> Photo(s, p.id)
                                    "download" -> Form { Download(s, p.id, "附件", p.extra) }
                                    "polls",
                                    "groupsPoll" -> PollDirectory(s, p)
                                    "editPoll",
                                    "postPoll" -> PollEditor(s, p)
                                    "voters" -> Voters(s, p)
                                    "users",
                                    "earned",
                                    "reviews",
                                    "badges",
                                    "comments",
                                    "author",
                                    "ranks" -> Directory(s, p)
                                    else -> Administration(s, p)
                                }
                            }
                        }
                    }
                if (s.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            }
        }
    }
}

@Composable
fun Tool(icon: ImageVector, title: String, action: () -> Unit) {
    IconButton(onClick = action) { Icon(icon, title, tint = Ink) }
}

@Composable
fun Avatar(user: J, size: Int = 36) {
    val url = user.a.str("avatarUrl")
    Box(
        Modifier.size(size.dp)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.primaryContainer),
        contentAlignment = Alignment.Center,
    ) {
        Text(user.name.take(1), fontWeight = FontWeight.Bold, color = Ink)
        if (url.startsWith("https://"))
            AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

@Composable
fun Hint(text: String, button: String = "", action: () -> Unit = {}) {
    Column(
        Modifier.fillMaxWidth().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(text, color = Muted)
        if (button.isNotEmpty()) OutlinedButton(action) { Text(button) }
    }
}

@Composable fun Gate(s: Session) = Hint("登录茶馆后即可使用", "登录茶馆") { s.login() }

@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Surface(modifier.fillMaxWidth(), shape = RoundedCornerShape(18.dp), color = Paper) {
        Column(
            Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp),
            content = content,
        )
    }
}

@Composable
fun Form(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        content = content,
    )
}

@Composable
fun Field(
    value: String,
    label: String,
    lines: Int = 1,
    secret: Boolean = false,
    update: (String) -> Unit,
) {
    OutlinedTextField(
        value,
        update,
        Modifier.fillMaxWidth(),
        label = { Text(label) },
        singleLine = lines == 1,
        minLines = lines,
        visualTransformation =
            if (secret) androidx.compose.ui.text.input.PasswordVisualTransformation()
            else androidx.compose.ui.text.input.VisualTransformation.None,
        keyboardOptions =
            androidx.compose.foundation.text.KeyboardOptions(
                keyboardType =
                    if (secret) androidx.compose.ui.text.input.KeyboardType.Password
                    else androidx.compose.ui.text.input.KeyboardType.Text
            ),
        shape = RoundedCornerShape(14.dp),
    )
}

@Composable
fun Confirm(label: String, close: () -> Unit, action: () -> Unit) {
    AlertDialog(
        close,
        title = { Text(label) },
        confirmButton = {
            TextButton({
                close()
                action()
            }) {
                Text("确认")
            }
        },
        dismissButton = { TextButton(close) { Text("取消") } },
    )
}

@Composable
fun More(items: Map<String, () -> Unit>) {
    if (items.isEmpty()) return
    var show by remember { mutableStateOf(false) }
    Box {
        Tool(Icons.Default.MoreHoriz, "更多操作") { show = true }
        DropdownMenu(show, { show = false }) {
            items.forEach { (name, fn) ->
                DropdownMenuItem(
                    { Text(name) },
                    {
                        show = false
                        fn()
                    },
                )
            }
        }
    }
}

@Composable
fun Pages(
    s: Session,
    path: String,
    query: Map<String, String> = emptyMap(),
    reload: Int = 0,
    empty: String = "暂无内容",
    content: @Composable (Record) -> Unit,
) {
    var rows by remember(path, query) { mutableStateOf(listOf<Record>()) }
    var next by remember(path, query) { mutableStateOf<Map<String, String>?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var extra by remember(path, query, reload) { mutableStateOf<Map<String, String>?>(null) }
    LaunchedEffect(path, query, reload, extra, retry) {
        loading = true
        error = ""
        try {
            if (query.containsKey("filter[q]")) delay(300)
            val doc =
                Doc(
                    s.api.fetch(
                        "api/" + path,
                        if (extra == null) query else (query - "page[near]") + extra.orEmpty(),
                    )
                )
            rows =
                ((if (extra == null) emptyList() else rows) + doc.rows.map { Record(it, doc) })
                    .distinctBy { it.id }
            next = doc.next?.takeIf { it != extra && doc.rows.isNotEmpty() }
        } catch (e: Exception) {
            if (isActive) error = e.notice()
        } finally {
            loading = false
        }
    }
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        items(rows, key = { it.id }) { content(it) }
        item {
            when {
                loading -> LinearProgressIndicator(Modifier.fillMaxWidth())
                error.isNotBlank() -> Hint(error, "重试") { retry++ }
                rows.isEmpty() -> Hint(empty)
                next != null -> Hint("", "加载更多") { extra = next }
            }
        }
    }
}
