package com.wflswiki.teahouse

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import org.json.JSONObject as J

@Composable
fun Login(s: Session) {
    var mode by rememberSaveable { mutableIntStateOf(0) }
    var name by rememberSaveable { mutableStateOf("") }
    var email by rememberSaveable { mutableStateOf("") }
    var pass by remember { mutableStateOf("") }
    var repeat by remember { mutableStateOf("") }
    val modes = listOf("登录", "注册", "找回密码")
    Form {
        Panel {
            Icon(Icons.Default.LocalCafe, null, Modifier.size(44.dp), tint = Ink)
            Text(
                "欢迎来到武外茶馆",
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                modes.forEachIndexed { i, t ->
                    FilterChip(
                        mode == i,
                        {
                            mode = i
                            pass = ""
                            repeat = ""
                        },
                        { Text(t) },
                    )
                }
            }
            if (mode != 2) Field(name, if (mode == 0) "用户名或邮箱" else "用户名") { name = it }
            if (mode != 0) Field(email, "邮箱") { email = it }
            if (mode != 2) Field(pass, "密码", secret = true) { pass = it }
            if (mode == 1) Field(repeat, "确认密码", secret = true) { repeat = it }
            Button(
                {
                    s.act {
                        val client = s.freshClient()
                        if (mode == 2) {
                            client.fetch("api/forgot", body = json("email" to email.trim()))
                            s.notice = "请检查密码重置邮件"
                            mode = 0
                        } else {
                            if (mode == 0) client.login(name.trim(), pass)
                            else
                                client.fetch(
                                    "register",
                                    body =
                                        json(
                                            "username" to name.trim(),
                                            "password" to pass,
                                            "email" to email.trim(),
                                        ),
                                )
                            pass = ""
                            repeat = ""
                            s.restore(client)
                        }
                    }
                },
                Modifier.fillMaxWidth(),
                enabled =
                    !s.busy &&
                        (mode == 2 || name.isNotBlank() && pass.isNotEmpty()) &&
                        (mode == 0 || email.contains('@')) &&
                        (mode != 1 || pass == repeat),
            ) {
                Text(modes[mode])
            }
            MenuItem(s, "处理激活或重置邮件", "mailLink")
            if (mode == 1) Text("注册后请检查邮箱并按说明激活账号。", color = Muted)
        }
    }
}

@Composable
fun Entry(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    action: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = action)
            .padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(icon, null, tint = Ink)
        Text(label, Modifier.weight(1f))
        Icon(Icons.Default.ChevronRight, null, tint = Muted)
    }
}

@Composable
fun Profile(s: Session) {
    var logout by remember { mutableStateOf(false) }
    val user = s.user
    Form {
        Panel {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Avatar(user, 62)
                Column(Modifier.weight(1f)) {
                    Text(
                        if (s.signed) user.name else "欢迎来喝茶",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        when {
                            !s.signed -> "登录后参与讨论"
                            user.a.yes("isAdmin") -> "管理员"
                            user.a.yes("wflsVerified") -> "已认证学生"
                            else -> "茶馆成员"
                        },
                        color = Ink,
                    )
                }
                Tool(Icons.Default.Refresh, "刷新状态") { s.act { s.restore(s.api) } }
            }
            if (!s.signed) Button({ s.login() }, Modifier.fillMaxWidth()) { Text("登录或注册") }
            else Entry("我的主页", Icons.Default.Person) { s.push(Page("member", user.name, user.id)) }
        }
        Panel {
            Entry("茶友名录", Icons.Default.People) { s.push(Page("users", "茶友名录")) }
            Entry("积分排行", Icons.Default.Leaderboard) { s.push(Page("ranks", "积分排行")) }
            Entry("全站投票", Icons.Default.Poll) { s.push(Page("polls", "全站投票")) }
            if (s.permissions.yes("canViewBadges"))
                Entry("徽章", Icons.Default.WorkspacePremium) { s.push(Page("badges", "徽章")) }
        }
        if (s.signed) {
            Panel {
                Entry("个人资料与偏好", Icons.Default.Settings) { s.push(Page("account", "个人资料与偏好")) }
                Entry("学生认证", Icons.Default.Verified) { s.push(Page("verify", "学生认证")) }
                Entry("账号安全与通知", Icons.Default.Security) { s.push(Page("security", "账号安全与通知")) }
                if (
                    s.permissions.yes("fof-upload.canUpload") ||
                        s.permissions.yes("fof-upload.canDownload")
                )
                    Entry("我的附件", Icons.Default.AttachFile) { s.push(Page("files", "我的附件")) }
                if (s.permissions.yes("canModerateVerification"))
                    Entry("审核学生认证", Icons.Default.FactCheck) { s.push(Page("reviews", "审核学生认证")) }
                if (s.permissions.yes("canViewFlags")) MenuItem(s, "举报队列", "flags")
                if (s.permissions.yes("canAudit")) MenuItem(s, "审计记录", "audit")
                if (s.admin) {
                    MenuItem(s, "茶馆管理", "admin")
                    MenuItem(s, "说书人管理", "storyAdmin")
                }
            }
            OutlinedButton({ logout = true }, Modifier.fillMaxWidth()) { Text("退出登录") }
        }
    }
    if (logout) Confirm("退出当前账号？", { logout = false }) { s.logout() }
}

@Composable
fun Settings(s: Session, p: Page) {
    var info by remember { mutableStateOf<J?>(null) }
    var failure by remember { mutableStateOf("") }
    var reload by remember { mutableIntStateOf(0) }
    val id = s.user.id
    LaunchedEffect(reload) {
        try {
            info = s.api.fetch("api/users/$id").obj("data").a
        } catch (e: Exception) {
            failure = e.notice()
        }
    }
    val a =
        info ?: return if (failure.isEmpty()) Hint("正在读取资料…") else Hint(failure, "重试") { reload++ }
    var year by rememberSaveable { mutableStateOf(a.str("wflsEnrollmentYear")) }
    var room by rememberSaveable { mutableStateOf(a.str("wflsClass")) }
    var name by remember { mutableStateOf(a.str("wflsRealName")) }
    var nick by rememberSaveable { mutableStateOf(a.str("nickname")) }
    var bio by rememberSaveable { mutableStateOf(a.str("bio")) }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var changes by remember { mutableStateOf(mapOf<String, Boolean>()) }
    var theme by remember { mutableStateOf(s.theme.ifBlank { "auto" }) }
    var confirm by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val picker =
        rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
            if (uri != null)
                s.act {
                    s.api.upload(context, uri, avatar = id)
                    s.restore(s.api)
                    reload++
                }
        }
    fun save(attrs: J) {
        s.act {
            s.api.patch("users", id, attrs)
            s.change()
            s.back()
            s.restore(s.api)
            s.notice = "已保存"
        }
    }
    Form {
        if (p.kind == "verify")
            Panel {
                Text(
                    if (a.yes("wflsVerified")) "认证已通过"
                    else if (a.str("wflsRealName").isBlank()) "提交学生认证" else "等待审核",
                    color = Ink,
                    fontWeight = FontWeight.Bold,
                )
                Field(year, "入学年份") { year = it.filter(Char::isDigit).take(4) }
                Field(room, "班级") { room = it.take(50) }
                Field(name, "真实姓名") { name = it.take(50) }
                Text("资料仅本人和有审核权限的管理人员可见。已认证账号修改后需重新审核。", color = Muted, fontSize = 14.sp)
                Button(
                    { confirm = true },
                    enabled =
                        !s.busy &&
                            year.toIntOrNull() in 2015..2035 &&
                            room.isNotBlank() &&
                            name.isNotBlank() &&
                            (year != a.str("wflsEnrollmentYear") ||
                                name.trim() != a.str("wflsRealName") ||
                                room.trim() != a.str("wflsClass")),
                ) {
                    Text("提交认证资料")
                }
            }
        else {
            val security = p.kind == "security"
            if (security)
                Panel {
                    MenuItem(s, "处理激活或重置邮件", "mailLink")
                    if (!a.yes("isEmailConfirmed"))
                        Command(s, "重发确认邮件") {
                            s.api.fetch("api/users/$id/send-confirmation", body = J())
                        }
                    Command(s, "恢复默认通知偏好") {
                        s.api.fetch("api/users/$id/notification-preferences", method = "DELETE")
                        changes = emptyMap()
                        reload++
                    }
                    Text(a.str("email"))
                    Field(email, "新邮箱") { email = it }
                    Field(password, "当前密码", secret = true) { password = it }
                    Button(
                        {
                            s.act {
                                val body =
                                    row("users", json("email" to email.trim()))
                                        .put("meta", json("password" to password))
                                body.obj("data").put("id", id)
                                password = ""
                                s.api.fetch("api/users/$id", body = body, method = "PATCH")
                                s.notice = "请检查新邮箱并完成确认"
                            }
                        },
                        enabled = email.contains('@') && password.isNotEmpty(),
                    ) {
                        Text("变更邮箱")
                    }
                    TextButton({
                        s.act {
                            s.api.fetch("api/forgot", body = json("email" to a.str("email")))
                            s.notice = "请查看重置邮件"
                        }
                    }) {
                        Text("发送密码重置邮件")
                    }
                }
            else
                Panel {
                    if (a.yes("canEditAvatar"))
                        Entry("更换头像", Icons.Default.PhotoCamera) { picker.launch("image/*") }
                    if (a.yes("canEditAvatar") && a.str("avatarUrl").isNotBlank())
                        Command(s, "移除头像") {
                            s.api.fetch("api/users/$id/avatar", method = "DELETE")
                            s.restore(s.api)
                            reload++
                        }
                    if (a.yes("canEditNickname")) Field(nick, "昵称") { nick = it }
                    if (a.yes("canEditBio")) Field(bio, "简介", 3) { bio = it }
                }
            val prefs = a.obj("preferences")
            val labels =
                mapOf(
                    "discloseOnline" to "显示在线状态",
                    "followAfterReply" to "回复后关注讨论",
                    "indexProfile" to "允许索引个人页",
                    "notify_discussionRenamed_alert" to "主题改名提醒",
                    "notify_postLiked_alert" to "点赞提醒",
                    "notify_userMentioned_alert" to "提及提醒",
                    "notify_newPost_alert" to "新回复提醒",
                )
            Panel {
                Text(if (security) "通知偏好" else "浏览偏好", fontWeight = FontWeight.Bold)
                if (!security && s.permissions.yes("canRevealAnonymousAuthors")) {
                    val key = "wflsRevealAnonymousAuthors"
                    Toggle("匿名板块显示真实作者", changes[key] ?: prefs.yes(key)) {
                        changes = changes + (key to it)
                    }
                }
                if (!security && prefs.has("colorScheme"))
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf("auto" to "系统", "light" to "浅色", "dark" to "深色").forEach { (v, t) ->
                            FilterChip(theme == v, { theme = v }, { Text(t) })
                        }
                    }
                prefs
                    .keys()
                    .asSequence()
                    .filter {
                        prefs.opt(it) is Boolean &&
                            (if (security) it.startsWith("notify_")
                            else it in labels && !it.startsWith("notify_"))
                    }
                    .toList()
                    .sorted()
                    .forEach { k ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                labels[k]
                                    ?: k.removePrefix("notify_")
                                        .replace("_email", " · 邮件")
                                        .replace("_alert", " · 站内"),
                                Modifier.weight(1f),
                            )
                            Switch(changes[k] ?: prefs.yes(k), { changes = changes + (k to it) })
                        }
                    }
                Button(
                    {
                        val attrs = J()
                        val settings = J(changes)
                        if (!security) {
                            if (nick != a.str("nickname"))
                                attrs.put("nickname", nick.trim().ifBlank { null } ?: J.NULL)
                            if (bio != a.str("bio")) attrs.put("bio", bio)
                            if (prefs.has("colorScheme")) settings.put("colorScheme", theme)
                        }
                        if (settings.length() > 0) attrs.put("preferences", settings)
                        save(attrs)
                    },
                    enabled = !s.busy,
                ) {
                    Text("保存修改")
                }
            }
        }
    }
    if (confirm)
        Confirm(
            if (a.yes("wflsVerified")) "提交后将暂时失去认证，直到重新审核通过。" else "确认提交认证资料？",
            { confirm = false },
        ) {
            save(
                json(
                    "wflsEnrollmentYear" to year.toInt(),
                    "wflsClass" to room.trim(),
                    "wflsRealName" to name.trim(),
                )
            )
        }
}

@Composable
fun Member(s: Session, p: Page) {
    var data by remember { mutableStateOf<J?>(null) }
    var error by remember { mutableStateOf("") }
    var reload by remember { mutableIntStateOf(0) }
    LaunchedEffect(reload) {
        try {
            data =
                s.api
                    .fetch(
                        "api/users/" + p.id,
                        mapOf("include" to "groups") +
                            if (p.id.toLongOrNull() == null) mapOf("bySlug" to "true")
                            else emptyMap(),
                    )
                    .obj("data")
        } catch (e: Exception) {
            error = e.notice()
        }
    }
    val user = data ?: return if (error.isEmpty()) Hint("正在读取…") else Hint(error, "重试") { reload++ }
    val route =
        mapOf("posts" to "comments", "discussions" to "author", "badges" to "earned")[p.extra]
    if (route != null)
        return Directory(
            s,
            p.copy(
                kind = route,
                id = if (route == "earned") user.id else user.a.str("slug").ifBlank { p.id },
            ),
        )
    Form {
        Panel {
            if (user.id == s.user.id || s.permissions.yes("canModerateVerification")) {
                val identity =
                    listOf("wflsEnrollmentYear", "wflsClass", "wflsRealName")
                        .map { user.a.str(it) }
                        .filter { it.isNotBlank() }
                if (identity.isNotEmpty())
                    Text(
                        identity.joinToString(" · ") +
                            if (user.a.yes("wflsVerified")) " · 已认证" else " · 待审核",
                        color = Ink,
                    )
            }
            Avatar(user, 64)
            Text(user.name, style = MaterialTheme.typography.titleLarge)
            Text(plain(user.a.str("bioHtml")))
            Text(
                "讨论 " +
                    user.a.optInt("discussionCount") +
                    "   帖子 " +
                    user.a.optInt("commentCount") +
                    "   积分 " +
                    user.a.optInt("points"),
                color = Muted,
            )
            if (s.signed && user.a.yes("canMessage") && user.id != s.user.id)
                Button({ s.push(Page("room", user.name, extra = user.id)) }) { Text("发送私信") }
        }
        Panel {
            if (
                s.signed &&
                    listOf(
                            "canEditGroups",
                            "canEditCredentials",
                            "canSuspend",
                            "canDelete",
                            "canEditAvatar",
                        )
                        .any { user.a.yes(it) }
            )
                MenuItem(s, "管理账号", "manage", user.id)
            if (s.permissions.yes("canGiveBadges") || s.permissions.yes("canModerateBadges"))
                MenuItem(s, "管理徽章", "grant", user.id)
            if (s.admin || user.a.yes("fof-upload-viewUserUploads"))
                MenuItem(s, "上传文件", "files", user.id)
            val slug = user.a.str("slug").ifBlank { user.a.str("username") }
            Entry("讨论", Icons.Default.Forum) { s.push(Page("author", "讨论", slug)) }
            Entry("回复", Icons.Default.Reply) { s.push(Page("comments", "回复", slug)) }
            if (s.permissions.yes("canViewUserBadges"))
                Entry("获得的徽章", Icons.Default.WorkspacePremium) {
                    s.push(Page("earned", "获得的徽章", user.id))
                }
        }
    }
}

@Composable
fun Directory(s: Session, p: Page) {
    var q by rememberSaveable { mutableStateOf("") }
    var reload by remember { mutableIntStateOf(0) }
    var approve by remember { mutableStateOf<Record?>(null) }
    val (path, params) =
        when (p.kind) {
            "reviews" -> "wfls-verification/pending" to emptyMap()
            "ranks" ->
                "users" to
                    mapOf("sort" to "-votes", "filter[rankable]" to "1", "include" to "ranks")
            "badges" -> "badges" to emptyMap()
            "earned" ->
                "user-badges" to mapOf("include" to "badge,badge.category", "filter[user]" to p.id)
            "author" -> "discussions" to mapOf("filter[author]" to p.id, "include" to "user,tags")
            "comments" ->
                "posts" to
                    mapOf(
                        "filter[author]" to p.id,
                        "include" to "discussion",
                        "sort" to "-createdAt",
                    )
            else -> "users" to if (q.isBlank()) emptyMap() else mapOf("filter[q]" to q.trim())
        }
    Column {
        Row(Modifier.padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            if (p.kind == "users") Box(Modifier.weight(1f)) { Field(q, "搜索茶友") { q = it } }
            else Spacer(Modifier.weight(1f))
            Tool(Icons.Default.Refresh, "刷新") { reload++ }
        }
        Pages(s, path, params, reload) { r ->
            when (p.kind) {
                "author" -> TopicCard(s, r)
                "comments" -> {
                    val topic = r.doc.single(r.item, "discussion")
                    Panel(
                        Modifier.clickable {
                            s.thread(topic.id, topic.a.str("title"), near = r.a.str("number"))
                        }
                    ) {
                        Text(topic.a.str("title"), color = Ink)
                        Text(plain(r.a.str("contentHtml")))
                    }
                }
                "reviews" ->
                    Panel {
                        Text(r.a.str("username"))
                        Text(
                            listOf("enrollmentYear", "class", "realName").joinToString(" · ") {
                                r.a.str(it)
                            }
                        )
                        Button({ approve = r }) { Text("审核通过") }
                    }
                "badges",
                "earned" -> BadgeEntry(s, p, r) { reload++ }
                else ->
                    Panel(Modifier.clickable { s.push(Page("member", r.item.name, r.id)) }) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Avatar(r.item)
                            Text(r.item.name, Modifier.weight(1f))
                            Text(
                                if (p.kind == "ranks") r.a.str("points") + " 积分"
                                else "@" + r.a.str("username"),
                                color = Muted,
                            )
                        }
                    }
            }
        }
    }
    approve?.let { r ->
        Confirm("通过该学生的认证？", { approve = null }) {
            s.act {
                s.api.fetch("api/wfls-verification/approve", body = json("userId" to r.id))
                reload++
            }
        }
    }
}
