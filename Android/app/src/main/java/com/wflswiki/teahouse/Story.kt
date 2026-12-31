package com.wflswiki.teahouse

import android.widget.TextView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.interaction.collectIsDraggedAsState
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
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import io.noties.markwon.Markwon
import io.noties.markwon.ext.latex.JLatexMathPlugin
import io.noties.markwon.inlineparser.MarkwonInlineParserPlugin
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import org.json.JSONArray
import org.json.JSONObject as J

data class Turn(
    val mine: Boolean,
    val text: String,
    val refs: List<J> = emptyList(),
    val files: List<J> = emptyList(),
)

fun discard(text: String, count: Int): String =
    text.substring(
        0,
        text.offsetByCodePoints(
            text.length,
            -count.coerceIn(0, text.codePointCount(0, text.length)),
        ),
    )

class StoryState {
    var draft by mutableStateOf("")
    var id by mutableStateOf("")
    var quota by mutableStateOf("")
    var messages by mutableStateOf(listOf<Turn>())
    var files by mutableStateOf(listOf<J>())
    var sending by mutableStateOf(false)
    var ready by mutableStateOf(false)
    private var job: Job? = null

    fun stop() {
        job?.cancel()
    }

    fun reset() {
        val running = job
        job = null
        sending = false
        running?.cancel()
        id = ""
        messages = emptyList()
        files = emptyList()
        draft = ""
    }

    fun send(scope: CoroutineScope, api: Api, error: (String) -> Unit) {
        if (sending || !ready || (draft.isBlank() && files.isEmpty())) return
        val original = draft
        val question = original.trim()
        if (question.codePointCount(0, question.length) > 6000) return
        val attachments = files
        val body = json("message" to question)
        if (id.isNotBlank()) body.put("conversation_id", id.toLong())
        if (attachments.isNotEmpty())
            body.put("attachment_ids", JSONArray(attachments.map { it.optLong("id") }))
        sending = true
        draft = ""
        files = emptyList()
        messages = messages + Turn(true, question, files = attachments) + Turn(false, "")
        job =
            scope.launch(start = CoroutineStart.LAZY) {
                fun restoreUnanswered() {
                    if (
                        job != coroutineContext[Job] ||
                            messages.lastOrNull()?.text?.isNotEmpty() != false
                    )
                        return
                    messages = messages.dropLast(2)
                    files = (attachments + files).distinctBy { it.id }
                    draft = listOf(original, draft).filter { it.isNotBlank() }.joinToString("\n")
                }
                try {
                    supervisorScope {
                        val events = Channel<J>(Channel.UNLIMITED)
                        val producer = async {
                            try {
                                api.stream(body) { events.trySend(it) }
                            } finally {
                                events.close()
                            }
                        }
                        for (event in events) {
                            ensureActive()
                            val last = messages.last()
                            when (event.str("type")) {
                                "meta" -> id = event.str("conversation_id").ifEmpty { id }
                                "delta" ->
                                    messages =
                                        messages.dropLast(1) +
                                            last.copy(text = last.text + event.str("text"))
                                "discard" ->
                                    messages =
                                        messages.dropLast(1) +
                                            last.copy(
                                                text = discard(last.text, event.optInt("chars"))
                                            )
                                "sources" ->
                                    messages =
                                        messages.dropLast(1) +
                                            last.copy(refs = event.list("sources"))
                                "done" ->
                                    if (!event.isNull("quota_remaining"))
                                        quota = "今日剩余 " + event.str("quota_remaining") + " tokens"
                            }
                        }
                        producer.await()
                    }
                } catch (e: CancellationException) {
                    restoreUnanswered()
                    throw e
                } catch (e: Exception) {
                    if (job == coroutineContext[Job]) {
                        restoreUnanswered()
                        if (e is ApiError && e.status == 401) ready = false
                        error(e.notice())
                    }
                } finally {
                    if (job == coroutineContext[Job]) {
                        job = null
                        sending = false
                    }
                }
            }
        job?.start()
    }
}

// Translate math boundaries for Markwon while leaving Markdown code spans untouched.
private val math =
    Regex(
        """```[\s\S]*?(?:```|$)|~~~[\s\S]*?(?:~~~|$)|`[^`]*`|\\\$|\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\\\((.+?)\\\)|\$(?!\s)([^$\n]+?)(?<!\s)\$"""
    )

fun mathMarkdown(text: String) =
    math.replace(text) { match ->
        val body = match.groupValues.drop(1).firstOrNull { it.isNotBlank() }?.trim()
        when {
            body == null -> match.value
            body.length > 1200 || body.count { it == '{' } > 80 -> "`" + body.replace("`", "") + "`"
            match.groupValues[1].isNotEmpty() || match.groupValues[2].isNotEmpty() ->
                "\n\n\$\$\n" + body + "\n\$\$\n\n"
            else -> "\$\$" + body + "\$\$"
        }
    }

fun storyRenderer(
    context: android.content.Context,
    px: Float,
    color: Int,
    open: (String) -> Unit,
): Markwon =
    Markwon.builder(context)
        .usePlugin(MarkwonInlineParserPlugin.create())
        .usePlugin(
            JLatexMathPlugin.create(px) { builder ->
                builder.inlinesEnabled(true)
                builder.theme().textColor(color).blockFitCanvas(true)
            }
        )
        .usePlugin(
            object : io.noties.markwon.AbstractMarkwonPlugin() {
                override fun configureConfiguration(
                    builder: io.noties.markwon.MarkwonConfiguration.Builder
                ) {
                    builder.linkResolver { _, link -> open(link) }
                }
            }
        )
        .build()

@Composable
fun RichText(text: String, s: Session) {
    val context = LocalContext.current
    val color = MaterialTheme.colorScheme.onSurface.toArgb()
    val px = with(LocalDensity.current) { 16.sp.toPx() }
    val renderer = remember(context, px, color) { storyRenderer(context, px, color, s::open) }
    AndroidView(
        factory = {
            TextView(it).apply {
                setTextIsSelectable(true)
                textSize = 16f
                setLineSpacing(3f, 1.12f)
            }
        },
        modifier = Modifier.fillMaxWidth(),
        update = { view ->
            view.setTextColor(color)
            if (view.tag != (text to renderer)) {
                view.tag = text to renderer
                runCatching { renderer.setMarkdown(view, mathMarkdown(text)) }
                    .onFailure { view.text = text }
            }
        },
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun InputBar(
    value: String,
    label: String,
    change: (String) -> Unit,
    enabled: Boolean,
    send: () -> Unit,
    stop: (() -> Unit)? = null,
    pick: (() -> Unit)? = null,
    dismissOnSend: Boolean = false,
) {
    val focus = LocalFocusManager.current
    Surface(color = Paper) {
        Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (pick != null) Tool(Icons.Default.AttachFile, "附件", pick)
            OutlinedTextField(
                value,
                change,
                Modifier.weight(1f),
                placeholder = { Text(label) },
                maxLines = 5,
                shape = RoundedCornerShape(20.dp),
            )
            if (WindowInsets.isImeVisible)
                Tool(Icons.Default.KeyboardHide, "收起键盘") { focus.clearFocus() }
            if (stop != null) Tool(Icons.Default.StopCircle, "停止回答", stop)
            else
                FilledIconButton(
                    {
                        if (dismissOnSend) focus.clearFocus(force = true)
                        send()
                    },
                    enabled = enabled,
                ) {
                    Icon(Icons.Default.ArrowUpward, "发送")
                }
        }
    }
}

@Composable
fun Story(s: Session) {
    if (!s.signed) return Gate(s)
    if (!s.user.a.yes("wflsVerified") && !s.user.a.yes("isAdmin"))
        return Hint("完成学生认证后即可使用说书人", "学生认证") { s.push(Page("verify", "学生认证")) }
    val c = s.chat
    val list = rememberLazyListState()
    val context = LocalContext.current
    var error by remember { mutableStateOf("") }
    var retry by remember { mutableIntStateOf(0) }
    var examples by remember { mutableStateOf(listOf("今天读什么？", "帮我整理大纲", "推荐一个词条")) }
    LaunchedEffect(retry) {
        try {
            val q = s.api.connect().obj("quota")
            c.ready = true
            error = ""
            c.quota = if (q.yes("unlimited")) "不限额" else "今日剩余 " + q.str("remaining") + " tokens"
            runCatching {
                    s.api
                        .fetch("api/examples", story = true)
                        .list("examples")
                        .map { it.str("text") }
                        .filter { it.isNotBlank() }
                        .take(3)
                }
                .getOrNull()
                ?.takeIf { it.isNotEmpty() }
                ?.let { examples = it }
        } catch (e: Exception) {
            if (isActive) {
                c.ready = false
                error = e.notice()
            }
        }
    }
    val picker =
        rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            if (uri != null) s.act { c.files = c.files + s.api.upload(context, uri, story = true) }
        }
    val dragging by list.interactionSource.collectIsDraggedAsState()
    var follow by remember { mutableStateOf(true) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(c.messages.size) {
        follow = true
        if (c.messages.isNotEmpty()) list.requestScrollToItem(c.messages.lastIndex)
    }
    LaunchedEffect(dragging, list.canScrollForward) {
        if (dragging) follow = false else if (!list.canScrollForward) follow = true
    }
    LaunchedEffect(c.sending, follow) {
        if (follow && c.sending)
            snapshotFlow { list.layoutInfo.visibleItemsInfo.lastOrNull()?.size }
                .collect {
                    if (!list.isScrollInProgress && list.canScrollForward) list.scrollBy(100000f)
                }
    }
    Column {
        if (error.isNotEmpty()) Hint(error, "重试") { retry++ }
        else if (!c.ready && c.quota.isNotEmpty()) Hint("说书人会话已过期", "重新连接") { retry++ }
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth(),
            list,
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (c.messages.isEmpty())
                item {
                    Column(
                        Modifier.fillMaxWidth().padding(top = 32.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(Icons.Default.AutoStories, null, Modifier.size(58.dp), tint = Ink)
                        Text(
                            "今天想聊点什么？",
                            style = MaterialTheme.typography.headlineSmall,
                            fontWeight = FontWeight.Bold,
                        )
                        Text("查词条、写草稿、学习辅导", color = Muted)
                        examples.forEach { sample ->
                            OutlinedButton({ c.draft = sample }) { Text(sample) }
                        }
                    }
                }
            itemsIndexed(c.messages) { i, m ->
                val clipboard = LocalClipboardManager.current
                Column(
                    Modifier.fillMaxWidth(),
                    horizontalAlignment = if (m.mine) Alignment.End else Alignment.Start,
                ) {
                    Surface(
                        shape = RoundedCornerShape(18.dp),
                        color = if (m.mine) MaterialTheme.colorScheme.primaryContainer else Paper,
                    ) {
                        Column(Modifier.padding(14.dp)) {
                            m.files.forEach { file -> Attachment(s, file) }
                            if (m.text.isBlank() && m.files.isEmpty())
                                Text(
                                    if (c.sending && i == c.messages.lastIndex) "正在思考…" else "已停止",
                                    color = Muted,
                                )
                            else if (m.mine) SelectionContainer { Text(m.text) }
                            else RichText(m.text, s)
                            m.refs.forEachIndexed { n, ref ->
                                val url = ref.str("url")
                                Text(
                                    "[" +
                                        ref.str("number").ifBlank { (n + 1).toString() } +
                                        "] " +
                                        ref.str("title").ifBlank { url },
                                    Modifier.clickable(enabled = url.isNotBlank()) { s.open(url) }
                                        .padding(vertical = 4.dp),
                                    fontSize = 13.sp,
                                    color = Ink,
                                )
                            }
                        }
                    }
                    if (!m.mine && m.text.isNotBlank())
                        TextButton({
                            clipboard.setText(androidx.compose.ui.text.AnnotatedString(m.text))
                        }) {
                            Text("复制原文")
                        }
                }
            }
        }
        if (!follow && list.canScrollForward)
            TextButton(
                {
                    scope.launch {
                        list.scrollToItem(c.messages.lastIndex)
                        list.scrollBy(100000f)
                        follow = true
                    }
                },
                Modifier.align(Alignment.CenterHorizontally),
            ) {
                Text("回到最新回答 ↓")
            }
        if (c.files.isNotEmpty())
            LazyRow {
                items(c.files) { file ->
                    InputChip(
                        true,
                        {
                            c.files = c.files - file
                            s.act {
                                s.api.fetch(
                                    "api/attachments/" + file.id,
                                    method = "DELETE",
                                    story = true,
                                )
                            }
                        },
                        { Text(file.str("filename") + " ×") },
                    )
                }
            }
        if (c.draft.codePointCount(0, c.draft.length) > 6000)
            Text("消息请控制在 6000 字以内", color = MaterialTheme.colorScheme.error)
        Text(
            "对话会保存并发送给第三方模型。" + c.quota,
            Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
            fontSize = 11.sp,
            color = Muted,
        )
        InputBar(
            c.draft,
            "问问说书人…",
            { c.draft = it },
            !s.busy &&
                c.ready &&
                c.draft.codePointCount(0, c.draft.length) <= 6000 &&
                (c.draft.isNotBlank() || c.files.isNotEmpty()),
            s::sendStory,
            if (c.sending) c::stop else null,
            if (c.ready && !s.busy && !c.sending && c.files.size < 4)
                ({
                    picker.launch(
                        arrayOf(
                            "image/jpeg",
                            "image/png",
                            "image/webp",
                            "application/pdf",
                            "text/plain",
                            "text/markdown",
                        )
                    )
                })
            else null,
            dismissOnSend = true,
        )
    }
}

@Composable
fun Attachment(s: Session, file: J) {
    val cr = LocalContext.current.contentResolver
    val save =
        rememberLauncherForActivityResult(
            ActivityResultContracts.CreateDocument("application/octet-stream")
        ) { uri ->
            if (uri != null)
                s.act {
                    withContext(Dispatchers.IO) {
                        s.api.download(file.id).use { input ->
                            cr.openOutputStream(uri)!!.use { input.copyTo(it) }
                        }
                    }
                    s.notice = "附件已保存"
                }
        }
    TextButton({ save.launch(file.str("filename")) }) { Text(file.str("filename")) }
}

@Composable
fun History(s: Session) {
    var rows by remember { mutableStateOf(listOf<J>()) }
    var q by rememberSaveable { mutableStateOf("") }
    var retry by remember { mutableIntStateOf(0) }
    var error by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    var remove by remember { mutableStateOf<String?>(null) }
    var editing by remember { mutableStateOf("") }
    var title by remember { mutableStateOf("") }
    val c = s.chat
    LaunchedEffect(retry) {
        loading = true
        try {
            s.api.connect()
            rows = s.api.fetch("api/conversations", story = true).list("conversations")
            error = ""
        } catch (e: Exception) {
            error = e.notice()
        } finally {
            loading = false
        }
    }
    Column(Modifier.padding(horizontal = 14.dp)) {
        Field(q, "搜索对话标题") { q = it }
        if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        else if (error.isNotEmpty()) Hint(error, "重试") { retry++ }
        else if (rows.isEmpty()) Hint("暂无对话")
        if (rows.isNotEmpty()) TextButton({ remove = "" }, enabled = !c.sending) { Text("清空历史") }
        LazyColumn {
            items(rows.filter { it.str("title").contains(q, true) }, key = { it.id }) { r ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(
                        {
                            s.act {
                                val turns =
                                    s.api
                                        .fetch("api/conversations/" + r.id, story = true)
                                        .list("messages")
                                        .map {
                                            Turn(
                                                it.str("role") == "user",
                                                it.str("content"),
                                                it.obj("sources").list("sources"),
                                                it.obj("sources").list("attachments"),
                                            )
                                        }
                                c.reset()
                                c.id = r.id
                                c.messages = turns
                                s.back()
                            }
                        },
                        Modifier.weight(1f),
                        enabled = !c.sending,
                    ) {
                        Text(r.str("title").ifBlank { "未命名对话" }, Modifier.fillMaxWidth())
                    }
                    if (!c.sending)
                        More(
                            mapOf(
                                "改名" to
                                    {
                                        editing = r.id
                                        title = r.str("title")
                                    },
                                "删除" to { remove = r.id },
                            )
                        )
                }
            }
        }
    }
    remove?.let { id ->
        Confirm(if (id.isEmpty()) "永久清空全部历史？" else "删除该对话？", { remove = null }) {
            s.act {
                s.api.fetch(
                    "api/conversations" + if (id.isEmpty()) "" else "/$id",
                    method = "DELETE",
                    story = true,
                )
                if (id.isEmpty() || id == c.id) c.reset()
                retry++
            }
        }
    }
    if (editing.isNotEmpty())
        AlertDialog(
            { editing = "" },
            text = { Field(title, "对话标题") { title = it } },
            confirmButton = {
                TextButton(
                    {
                        s.act {
                            s.api.fetch(
                                "api/conversations/$editing",
                                body = json("title" to title.trim()),
                                method = "PATCH",
                                story = true,
                            )
                            editing = ""
                            retry++
                        }
                    },
                    enabled = title.isNotBlank(),
                ) {
                    Text("保存")
                }
            },
        )
}

@Composable
fun Stats(s: Session) {
    var stats by remember { mutableStateOf(J()) }
    var error by remember { mutableStateOf("") }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(retry) {
        try {
            s.api.connect()
            stats = s.api.fetch("api/admin/stats", story = true)
            error = ""
        } catch (e: Exception) {
            error = e.notice()
        }
    }
    if (error.isNotEmpty()) return Hint(error, "重试") { retry++ }
    if (stats.length() == 0) return Hint("正在读取统计…")
    LazyColumn(
        contentPadding = PaddingValues(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item {
            Panel {
                Details(stats)
                TextButton({ retry++ }) { Text("刷新统计") }
            }
        }
        items(listOf("today" to "今天", "last_7_days" to "最近七天", "last_30_days" to "最近三十天")) {
            (k, title) ->
            val a = stats.obj("periods").obj(k)
            Panel {
                Text(title, fontWeight = FontWeight.Bold)
                Text("活跃用户 " + a.str("active_users") + " · 提问 " + a.str("questions"))
                Text("用量 " + a.str("tokens") + " tokens")
            }
        }
        item { Text("今日活跃茶友", fontWeight = FontWeight.Bold) }
        items(stats.list("active_users_today")) { user ->
            Panel {
                Details(user)
                Text("用量 " + user.str("tokens"))
            }
        }
        item { Text("近三十天提问趋势", fontWeight = FontWeight.Bold) }
        val trend = stats.list("trend").takeLast(30)
        val peak = trend.maxOfOrNull { it.optInt("questions") }?.coerceAtLeast(1) ?: 1
        items(trend) { day ->
            val n = day.optInt("questions")
            Text(day.str("date") + " · $n 次")
            LinearProgressIndicator(progress = { n.toFloat() / peak }, Modifier.fillMaxWidth())
        }
    }
}
