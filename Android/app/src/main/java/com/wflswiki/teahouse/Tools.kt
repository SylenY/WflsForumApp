package com.wflswiki.teahouse

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.*
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject as J

val Session.admin
    get() = user.a.yes("isAdmin")

fun Session.go(
    id: String,
    label: String,
    key: String = "",
    record: Record? = null,
    extra: String = "",
) = push(Page(id, label, key, record, extra))

fun J.keysList() = keys().asSequence().toList().sorted()

fun J.ids(k: String) =
    optJSONArray(k)?.let { a -> (0 until a.length()).map { a.optString(it) }.toSet() }.orEmpty()

fun refs(type: String, ids: Collection<String>) =
    json("data" to JSONArray(ids.map { ref(type, it) }))

@Composable
fun Toggle(label: String, value: Boolean, enabled: Boolean = true, set: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(value, set, enabled = enabled)
    }
}

@Composable
fun Command(
    s: Session,
    label: String,
    enabled: Boolean = true,
    question: String = "确认$label？",
    announce: Boolean = true,
    action: suspend () -> Unit,
) {
    var asking by remember { mutableStateOf(false) }
    TextButton({ asking = true }, enabled = enabled && !s.busy) { Text(label) }
    if (asking)
        Confirm(question, { asking = false }) {
            s.act {
                action()
                if (announce) s.notice = "操作成功"
            }
        }
}

@Composable
fun Loaded(
    s: Session,
    key: Any,
    request: suspend Api.() -> J,
    content: @Composable (J, () -> Unit) -> Unit,
) {
    var revision by remember { mutableIntStateOf(0) }
    var result by remember(key, revision) { mutableStateOf<J?>(null) }
    var error by remember(key, revision) { mutableStateOf("") }
    LaunchedEffect(key, revision) {
        try {
            result = s.api.request()
        } catch (e: Exception) {
            if (isActive) error = e.notice()
        }
    }
    val item = result
    if (item != null) key(item) { content(item) { revision++ } }
    else if (error.isNotEmpty()) Hint(error, "重试") { revision++ }
    else LinearProgressIndicator(Modifier.fillMaxWidth())
}

@Composable
fun Upload(
    s: Session,
    label: String,
    path: String,
    field: String,
    mime: String = "image/*",
    after: (J) -> Unit = {},
) {
    val ctx = LocalContext.current
    val picker =
        rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
            if (uri != null)
                s.act {
                    val data = s.api.upload(ctx, uri, path = path, field = field)
                    after(data)
                    s.notice = "上传成功"
                }
        }
    OutlinedButton({ picker.launch(mime) }, enabled = !s.busy) { Text(label) }
}

@Composable
fun MenuItem(
    s: Session,
    name: String,
    kind: String,
    key: String = "",
    record: Record? = null,
    extra: String = "",
) = Entry(name, Icons.Default.ChevronRight) { s.go(kind, name, key, record, extra) }

@Composable
fun Details(j: J) {
    SelectionContainer {
        Column {
            j.keysList()
                .filterNot {
                    it.contains(Regex("(?i)password|token|secret|privatekey|apikey|session|cookie"))
                }
                .forEach { k ->
                    val value = j.str(k)
                    if (value.isNotBlank() && j.opt(k) !is J && j.opt(k) !is JSONArray)
                        Text(
                            (names[k] ?: k) + "  " + value,
                            Modifier.padding(vertical = 4.dp),
                            fontSize = 14.sp,
                        )
                }
        }
    }
}

val names =
    mapOf(
        "active_users" to "活跃人数",
        "tokens" to "用量",
        "questions" to "提问数",
        "username" to "用户名",
        "name" to "名称",
        "email" to "邮箱",
        "password" to "密码",
        "createdAt" to "创建时间",
        "created_at" to "创建时间",
        "status" to "状态",
        "subject" to "科目",
        "volume" to "册次",
        "title" to "标题",
        "description" to "简介",
        "slug" to "链接标识",
        "color" to "颜色",
        "icon" to "图标",
        "points" to "积分",
        "action" to "操作",
        "reason" to "原因",
        "size" to "大小",
        "filename" to "文件名",
        "user" to "用户",
        "actor" to "操作者",
        "discussion" to "讨论",
        "client" to "客户端",
        "ip" to "IP 地址",
        "q" to "关键词",
        "date" to "日期 YYYY-MM-DD",
        "namePlural" to "用户组复数名称",
        "nameSingular" to "用户组单数名称",
        "defaultSort" to "默认排序",
        "isHidden" to "隐藏",
        "isRestricted" to "限制访问",
        "isVisible" to "可见",
        "isEnabled" to "启用",
        "isActive" to "启用",
        "iconColor" to "图标颜色",
        "backgroundColor" to "背景色",
        "categoryId" to "分类编号",
        "triggerConfig" to "自动授予规则",
        "actions" to "奖励及通知",
        "keywords" to "关键词",
        "autoUpdateData" to "自动更新",
        "estimatedReadingTime" to "预计阅读分钟数",
    )

@Composable
fun AccountLink(s: Session, p: Page) {
    var link by remember { mutableStateOf(p.id) }
    var pass by remember { mutableStateOf("") }
    var repeat by remember { mutableStateOf("") }
    val token = link.trim().removePrefix("$FORUM/").split('/')
    val reset = token.firstOrNull() == "reset"
    Form {
        Panel {
            Field(link, "粘贴茶馆激活或重置链接") { link = it }
            if (reset) {
                Field(pass, "新密码", secret = true) { pass = it }
                Field(repeat, "确认密码", secret = true) { repeat = it }
            }
            Command(
                s,
                if (reset) "重置密码" else "激活邮箱",
                token.size == 2 &&
                    (if (reset) pass.isNotBlank() && pass == repeat else token.first() == "confirm"),
            ) {
                val client = s.freshClient()
                client.mailAction(token.last(), if (reset) pass else null)
                s.restore(client)
            }
        }
    }
}

@Composable
fun TagPicker(s: Session, p: Page) {
    val current = p.row ?: return
    var selected by remember {
        mutableStateOf(current.doc.related(current.item, "tags").map { it.id }.toSet())
    }
    Form {
        Panel {
            s.boards
                .filter { it.a.yes("canAddToDiscussion") || it.id in selected }
                .forEach { tag ->
                    Toggle(tag.a.str("name"), tag.id in selected) {
                        selected = if (it) selected + tag.id else selected - tag.id
                    }
                }
            Command(s, "保存标签", selected.isNotEmpty()) {
                s.api.patch("discussions", p.id, J(), json("tags" to refs("tags", selected)))
                s.change()
                s.back()
            }
        }
    }
}

@Composable
fun ManageMember(s: Session, p: Page) {
    val create = p.id.isBlank()
    if (create && !s.admin) return Gate(s)
    Loaded(
        s,
        p.id,
        {
            if (create) J()
            else
                fetch("api/users/" + p.id, mapOf("include" to "groups")).apply {
                    if (obj("data").a.yes("canEditGroups"))
                        put("groups", fetch("api/groups").optJSONArray("data"))
                }
        },
    ) { j, reload ->
        val item = j.obj("data")
        val a = item.a
        val id = p.id
        val me = id == s.user.id
        var groups by remember {
            mutableStateOf(item.rel("groups").list("data").map { it.id }.toSet())
        }
        var name by remember { mutableStateOf(a.str("username")) }
        var email by remember { mutableStateOf(a.str("email")) }
        var pass by remember { mutableStateOf("") }
        var activate by remember { mutableStateOf(false) }
        Form {
            if (create || a.yes("canEditCredentials") && ("1" !in groups || s.admin))
                Panel {
                    Field(name, "用户名") { name = it }
                    if (!me) {
                        Field(email, "邮箱") { email = it }
                        Field(pass, if (create) "密码" else "新密码（留空不改）", secret = true) { pass = it }
                    }
                    if (create) Toggle("直接激活邮箱", activate) { activate = it }
                    Command(
                        s,
                        if (create) "创建账号" else "保存账号",
                        name.isNotBlank() &&
                            (me || email.contains('@')) &&
                            (!create || pass.isNotEmpty()),
                    ) {
                        val v = J()
                        if (name != a.str("username")) v.put("username", name.trim())
                        if (!me && email != a.str("email")) v.put("email", email.trim())
                        if (pass.isNotBlank()) v.put("password", pass)
                        if (create) {
                            s.api.fetch(
                                "api/users",
                                body = row("users", v.put("isEmailConfirmed", activate)),
                            )
                            s.back()
                        } else {
                            s.api.patch("users", id, v)
                            if (me) s.restore(s.api)
                            reload()
                        }
                    }
                    if (!create && !me && s.admin && !a.yes("isEmailConfirmed"))
                        Command(s, "激活邮箱") {
                            s.api.patch("users", id, json("isEmailConfirmed" to true))
                            reload()
                        }
                }
            if (a.yes("canEditGroups"))
                Panel {
                    Text("用户组", fontWeight = FontWeight.Bold)
                    j.list("groups")
                        .filter { it.id !in listOf("2", "3") }
                        .forEach { g ->
                            Toggle(
                                g.a.str("nameSingular"),
                                g.id in groups,
                                g.id != "1" || (!me && s.admin),
                            ) {
                                groups = if (it) groups + g.id else groups - g.id
                            }
                        }
                    Command(s, "更新用户组") {
                        s.api.patch("users", id, J(), json("groups" to refs("groups", groups)))
                        reload()
                    }
                }
            if (a.yes("canEditAvatar"))
                Panel {
                    Upload(s, "更换头像", "api/users/$id/avatar", "avatar") { reload() }
                    if (a.str("avatarUrl").isNotBlank())
                        Command(s, "移除头像") {
                            s.api.fetch("api/users/$id/avatar", method = "DELETE")
                            if (me) s.restore(s.api)
                            reload()
                        }
                }
            if (a.yes("canSuspend") && !me)
                Panel {
                    var days by remember { mutableStateOf("") }
                    var reason by remember { mutableStateOf("") }
                    var note by remember { mutableStateOf("") }
                    Text("封禁至 " + a.str("suspendedUntil").ifBlank { "未封禁" })
                    Field(days, "封禁天数") { days = it.filter(Char::isDigit).take(4) }
                    Field(reason, "内部原因") { reason = it }
                    Field(note, "给茶友的说明") { note = it }
                    listOf("限时封禁", "永久封禁", "解除封禁").forEachIndexed { i, t ->
                        Command(
                            s,
                            t,
                            i != 0 || (days.toLongOrNull() ?: 0) > 0,
                            "确认对「" + item.name + "」执行" + t + "？",
                        ) {
                            val until =
                                when (i) {
                                    0 -> Instant.now().plusSeconds(days.toLong() * 86400).toString()
                                    1 -> "2038-01-01T00:00:00Z"
                                    else -> null
                                }
                            s.api.patch(
                                "users",
                                id,
                                json(
                                    "suspendedUntil" to until,
                                    "suspendReason" to reason,
                                    "suspendMessage" to note,
                                ),
                            )
                            reload()
                        }
                    }
                }
            if (!me && a.yes("canDelete"))
                Command(s, "永久删除账号", question = "永久删除「" + item.name + "」？此操作无法恢复。") {
                    s.api.fetch("api/users/$id", method = "DELETE")
                    s.back()
                    if (s.page?.kind == "member") s.back()
                    s.change()
                }
        }
    }
}

@Composable
fun Files(s: Session, p: Page, insert: ((String) -> Unit)? = null) {
    val id = p.id.ifBlank { s.user.id }
    val mine = id == s.user.id
    Loaded(s, id, { fetch("api/users/" + s.user.id).obj("data").a }) { a, reload ->
        var shared by rememberSaveable { mutableStateOf(false) }
        var rev by remember { mutableIntStateOf(0) }
        val ctx = LocalContext.current
        val clip = LocalClipboardManager.current
        val pick =
            rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
                if (uri != null)
                    s.act {
                        s.api.upload(ctx, uri, shared = shared)
                        rev++
                    }
            }
        Column {
            Row(
                Modifier.padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (
                    mine &&
                        (a.yes("fof-upload-accessSharedFiles") ||
                            a.yes("fof-upload-uploadSharedFiles"))
                )
                    FilterChip(shared, { shared = !shared }, { Text("共享文件") })
                Spacer(Modifier.weight(1f))
                if (
                    mine &&
                        (if (shared) a.yes("fof-upload-uploadSharedFiles")
                        else s.permissions.yes("fof-upload.canUpload"))
                )
                    TextButton({ pick.launch("*/*") }) { Text("上传文件") }
                Tool(Icons.Default.Refresh, "刷新", reload)
            }
            Pages(
                s,
                "files",
                if (shared) mapOf("filter[shared]" to "1") else mapOf("filter[user]" to id),
                rev,
                "暂无文件",
            ) { r ->
                val v = r.a
                val url = v.str("url")
                val code = v.str("bbcode")
                Panel {
                    Text(v.str("baseName").ifBlank { url }, fontWeight = FontWeight.Bold)
                    if (v.str("type").startsWith("image/"))
                        coil.compose.AsyncImage(url, "附件预览", Modifier.heightIn(max = 240.dp))
                    SelectionContainer { Text(code) }
                    if (insert != null) Button({ insert(code.ifBlank { url }) }) { Text("插入正文") }
                    if (v.str("uuid").isNotEmpty()) Download(s, v.str("uuid"), v.str("baseName"))
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        TextButton({
                            clip.setText(AnnotatedString(code.ifEmpty { url }))
                            s.notice = "已复制"
                        }) {
                            Text("复制引用")
                        }
                        TextButton({ s.open(url) }) { Text("打开") }
                        if (v.yes("canHide"))
                            Command(s, if (v.yes("hidden")) "取消隐藏" else "隐藏") {
                                s.api.fetch(
                                    "api/fof/upload/hide",
                                    body = json("uuid" to v.str("uuid")),
                                    method = "PATCH",
                                )
                                rev++
                            }
                        if (v.yes("canDelete"))
                            Command(s, "永久删除文件") {
                                s.api.fetch("api/files/" + r.id, method = "DELETE")
                                rev++
                            }
                    }
                }
            }
        }
    }
}
