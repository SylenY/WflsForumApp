package com.wflswiki.teahouse

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject as J

@Composable
fun Administration(s: Session, p: Page) {
    val mod = s.permissions.yes("canModerateBadges")
    when {
        p.kind == "holders" ->
            Pages(s, "user-badges", mapOf("filter[badge]" to p.id, "include" to "badge,user")) { r
                ->
                Panel {
                    MenuItem(s, r.user.name, "member", r.user.id)
                    Text(stamp(r.a.str("earnedAt")))
                }
            }
        !s.signed -> Gate(s)
        p.kind == "grant" && (mod || s.permissions.yes("canGiveBadges")) -> Grant(s, p.id)
        p.kind == "flags" && s.permissions.yes("canViewFlags") -> Moderation(s, false)
        p.kind == "audit" && (s.admin || s.permissions.yes("canAudit")) -> Moderation(s, true)
        p.kind == "seo" && (s.admin || s.permissions.yes("canConfigureSeo")) ->
            Loaded(s, p.id, { fetch("api/seo_meta/" + p.id) }) { result, _ ->
                ResourceForm(s, "seo_meta", result.getJSONObject("data"))
            }
        !s.admin -> Hint("需要管理权限")
        else ->
            when (p.kind) {
                "admin" ->
                    Form {
                        Panel {
                            MenuItem(s, "站点与扩展设置", "config")
                            MenuItem(s, "用户组与权限", "permissions")
                            MenuItem(s, "新建茶友", "manage")
                            MenuItem(s, "管理茶友", "users")
                            MenuItem(s, "审计记录", "audit")
                        }
                        Panel {
                            resourceNames.forEach { (k, title) ->
                                MenuItem(s, title + "管理", "catalog", k)
                            }
                            MenuItem(s, "徽章任务", "badgeJobs")
                            MenuItem(s, "页面元数据", "metadata")
                        }
                        Panel {
                            MenuItem(s, "扩展管理", "extensions")
                            MenuItem(s, "邮件配置", "config", "mail_")
                            MenuItem(s, "标志与上传", "assets")
                            MenuItem(s, "网页应用与推送", "pwa")
                            MenuItem(s, "任务队列", "queues")
                            MenuItem(s, "访问统计", "statistics")
                            MenuItem(s, "系统维护", "maintenance")
                        }
                    }
                "storyAdmin",
                "usage",
                "books",
                "chats",
                "transcript" -> StoryManagement(s, p)
                "catalog" -> Catalog(s, p.id)
                "resource" -> ResourceForm(s, p.id, p.row?.item ?: J())
                "badgeJobs" -> BadgeJobs(s)
                "metadata" ->
                    Pages(s, "seo_meta") { r ->
                        Panel { MenuItem(s, r.a.str("title").ifBlank { r.id }, "seo", r.id) }
                    }
                "config",
                "permissions",
                "extensions" ->
                    Loaded(s, p.key, { admin() }) { data, reload ->
                        when (p.kind) {
                            "config" -> Configuration(s, p.id, data, reload)
                            "permissions" -> Permissions(s, data, reload)
                            else -> Extensions(s, data, reload)
                        }
                    }
                "readme" ->
                    Loaded(s, p.id, { fetch("api/extension-readmes/" + p.id) }) { j, _ ->
                        Form { RichText(plain(j.obj("data").a.str("content")), s) }
                    }
                "queues" -> Queues(s)
                "statistics" -> Statistics(s)
                "assets",
                "pwa" -> SiteAssets(s, p.kind == "pwa")
                "maintenance" -> Maintenance(s)
                else -> Hint("页面不存在")
            }
    }
}

@Composable
fun Moderation(s: Session, audit: Boolean) {
    var filters by rememberSaveable { mutableStateOf(false) }
    val fields = remember { mutableStateMapOf<String, String>() }
    var query by remember { mutableStateOf(mapOf<String, String>()) }
    var ascending by remember { mutableStateOf(false) }
    var reload by remember { mutableIntStateOf(0) }
    if (filters)
        return Form {
            Panel {
                for (k in
                    listOf("q", "action", "actor", "user", "discussion", "ip", "client")) Field(
                    fields[k].orEmpty(),
                    names[k] ?: k,
                ) {
                    fields[k] = it
                }
                Toggle("最早优先", ascending) { ascending = it }
                Button({
                    query =
                        fields
                            .filterValues { it.isNotBlank() }
                            .mapKeys { "filter[" + it.key + "]" } +
                            ("sort" to if (ascending) "createdAt" else "-createdAt")
                    filters = false
                }) {
                    Text("应用筛选")
                }
                TextButton({
                    fields.clear()
                    query = emptyMap()
                    ascending = false
                    filters = false
                }) {
                    Text("清除筛选")
                }
            }
        }
    Column {
        if (audit) TextButton({ filters = true }) { Text("筛选审计记录") }
        Pages(s, if (audit) "audit" else "flags", query, reload) { r ->
            Panel {
                val post = r.doc.single(r.item, "post")
                val discussion = r.doc.single(if (audit) r.item else post, "discussion")
                Details(r.a)
                for (k in listOf("actor", "user")) {
                    val u = r.doc.single(r.item, k)
                    if (u.id.isNotEmpty())
                        MenuItem(s, (names[k] ?: k) + " · " + u.name, "member", u.id)
                }
                if (post.a.has("contentHtml")) Text(plain(post.a.str("contentHtml")))
                if (discussion.id.isNotEmpty())
                    TextButton({ s.thread(discussion.id, near = post.a.str("number")) }) {
                        Text(discussion.a.str("title").ifBlank { "查看讨论" })
                    }
                if (!audit && post.id.isNotEmpty())
                    Command(s, "清除此帖的举报") {
                        s.api.fetch("api/posts/" + post.id + "/flags", method = "DELETE")
                        reload++
                    }
                if (audit) Details(r.a.obj("payload"))
            }
        }
    }
}

@Composable
fun BadgeEntry(s: Session, p: Page, r: Record, reload: () -> Unit) {
    val earned = p.kind == "earned"
    val badge = if (earned) r.doc.single(r.item, "badge") else r.item
    Panel {
        MenuItem(s, badge.a.str("name").ifBlank { "徽章获得者" }, "holders", badge.id)
        Text(plain(badge.a.str("description")), color = Muted)
        if (earned) {
            Text(
                listOf(stamp(r.a.str("earnedAt")), r.a.str("reason"))
                    .filter { it.isNotBlank() }
                    .joinToString(" · ")
            )
            if (s.user.id == p.id)
                Row {
                    for ((k, title) in
                        listOf(
                            "toggleFavorite" to if (r.a.yes("isPrimary")) "取消精选" else "设为精选",
                            "toggleVisibility" to if (r.a.yes("showOnCard")) "从资料卡隐藏" else "显示在资料卡",
                        )) if (k != "toggleVisibility" || !r.a.yes("isPrimary"))
                        Command(s, title) {
                            s.api.fetch(
                                "api/user-badges/" + r.id + "/toggle",
                                body = json("action" to k),
                            )
                            reload()
                        }
                }
            if (s.permissions.yes("canModerateBadges") && r.a.str("grantedBy") == "manual")
                Command(s, "撤销授予") {
                    s.api.fetch("api/user-badges/" + r.id, method = "DELETE")
                    reload()
                }
        }
    }
}

suspend fun Api.allRows(type: String, params: Map<String, String> = emptyMap()): List<J> {
    val seen = mutableSetOf<Map<String, String>>()
    var page = emptyMap<String, String>()
    val items = mutableListOf<J>()
    do {
        require(seen.add(page)) { "分页重复，请重新加载" }
        val doc = Doc(fetch("api/$type", params + page))
        items.addAll(doc.rows)
        page = doc.next.orEmpty()
        require(page.isNotEmpty() || doc.raw.obj("links").str("next").isBlank()) { "无法获取完整列表" }
    } while (page.isNotEmpty())
    return items
}

@Composable
fun Grant(s: Session, user: String) {
    Loaded(
        s,
        user,
        {
            json(
                "list" to JSONArray(allRows("badges")),
                "earned" to
                    JSONArray(
                        allRows("user-badges", mapOf("filter[user]" to user, "include" to "badge"))
                    ),
            )
        },
    ) { j, reload ->
        val assigned = j.list("earned").map { it.rel("badge").obj("data").id }
        var reason by remember { mutableStateOf("") }
        Form {
            Panel {
                MenuItem(s, "已获徽章", "earned", user)
                Field(reason, "授予理由") { reason = it }
                j.list("list")
                    .filter {
                        it.a.yes("isActive") &&
                            it.id !in assigned &&
                            it.a.obj("triggerConfig").list("conditions").isEmpty()
                    }
                    .forEach { badge ->
                        Command(s, "授予 " + badge.a.str("name")) {
                            s.api.fetch(
                                "api/user-badges",
                                body =
                                    row(
                                        "user-badges",
                                        json(
                                            "userId" to user,
                                            "badgeId" to badge.id,
                                            "reason" to reason.trim(),
                                        ),
                                    ),
                            )
                            reload()
                        }
                    }
                if (s.permissions.yes("canModerateBadges"))
                    Command(s, "重新计算此人徽章") {
                        s.api.fetch(
                            "api/badges/recalculate",
                            body =
                                json(
                                    "userId" to user.toInt(),
                                    "noRevoke" to true,
                                    "reapplyActions" to false,
                                ),
                        )
                        reload()
                    }
            }
        }
    }
}

@Composable
fun BadgeJobs(s: Session) {
    Loaded(s, "jobs", { fetch("api/badges/recalculate/jobs") }) { j, reload ->
        Form {
            Panel {
                Command(s, "安装默认徽章") {
                    s.api.fetch("api/badges/install-defaults", body = J())
                    reload()
                }
                Command(s, "同步徽章人数") {
                    s.api.fetch("api/badges/sync-counts", body = J())
                    reload()
                }
                var user by remember { mutableStateOf("") }
                var badge by remember { mutableStateOf("") }
                var keep by remember { mutableStateOf(true) }
                var actions by remember { mutableStateOf(false) }
                Field(user, "茶友编号，留空为全部") { user = it }
                Field(badge, "徽章编号，留空为全部") { badge = it }
                Toggle("保留现有徽章", keep) { keep = it }
                Toggle("重新执行奖励操作", actions) { actions = it }
                Command(
                    s,
                    "重新计算徽章",
                    listOf(user, badge).all { it.isBlank() || (it.toIntOrNull() ?: 0) > 0 },
                ) {
                    val body = json("noRevoke" to keep, "reapplyActions" to actions)
                    user.toIntOrNull()?.let { body.put("userId", it) }
                    badge.toIntOrNull()?.let { body.put("badgeId", it) }
                    s.api.fetch("api/badges/recalculate", body = body)
                    reload()
                }
                TextButton(reload) { Text("刷新任务") }
            }
            j.list("jobs").forEach { job ->
                Panel {
                    Details(job)
                    listOf("取消任务", "强制取消", "标记失败").forEachIndexed { i, label ->
                        Command(s, label) {
                            s.api.fetch(
                                "api/badges/recalculate/cancel",
                                body =
                                    json(
                                        "id" to job.id,
                                        "force" to (i > 0),
                                        "markFailed" to (i == 2),
                                    ),
                            )
                            reload()
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun StoryManagement(s: Session, p: Page) {
    Loaded(s, p.key, { connect() }) { me, _ ->
        if (!me.yes("is_admin")) Hint("当前账号没有说书人管理权限")
        else
            when (p.kind) {
                "storyAdmin" ->
                    Form {
                        Panel {
                            MenuItem(s, "用量统计", "usage")
                            MenuItem(s, "课本知识库", "books")
                            MenuItem(s, "对话审计", "chats")
                        }
                    }
                "usage" -> Stats(s)
                "books" ->
                    Loaded(s, "books", { fetch("api/admin/textbooks", story = true) }) { j, reload
                        ->
                        val ctx = LocalContext.current
                        var subject by rememberSaveable { mutableStateOf("") }
                        var volume by rememberSaveable { mutableStateOf("") }
                        var file by remember { mutableStateOf<android.net.Uri?>(null) }
                        val pick =
                            rememberLauncherForActivityResult(
                                ActivityResultContracts.GetContent()
                            ) {
                                file = it
                            }
                        Form {
                            Panel {
                                Field(subject, "科目") { subject = it }
                                Field(volume, "册次") { volume = it }
                                TextButton({ pick.launch("application/pdf") }) {
                                    Text(file?.lastPathSegment ?: "选择 PDF")
                                }
                                Command(
                                    s,
                                    "上传教材",
                                    file != null && subject.isNotBlank() && volume.isNotBlank(),
                                ) {
                                    s.api.textbook(
                                        ctx,
                                        requireNotNull(file),
                                        subject.trim(),
                                        volume.trim(),
                                    )
                                    file = null
                                    subject = ""
                                    volume = ""
                                    reload()
                                }
                                TextButton(reload) { Text("刷新状态") }
                            }
                            j.list("textbooks").forEach { book ->
                                val base = "api/admin/textbooks/" + book.id
                                Panel {
                                    Details(book)
                                    Row {
                                        Command(
                                            s,
                                            "重建索引",
                                            book.str("status") !in
                                                listOf("queued", "processing", "summarizing"),
                                        ) {
                                            s.api.fetch("$base/rebuild", body = J(), story = true)
                                            reload()
                                        }
                                        Command(
                                            s,
                                            "删除课本",
                                            question = "删除课本「" + book.str("filename") + "」？",
                                        ) {
                                            s.api.fetch(base, method = "DELETE", story = true)
                                            reload()
                                        }
                                    }
                                }
                            }
                        }
                    }
                "chats" -> {
                    val fields = remember { mutableStateMapOf<String, String>() }
                    var search by remember { mutableStateOf(emptyMap<String, String>()) }
                    var offset by rememberSaveable { mutableIntStateOf(0) }
                    var filters by remember { mutableStateOf(false) }
                    if (filters)
                        Form {
                            Panel {
                                listOf("q", "user", "date").forEach { k ->
                                    Field(fields[k].orEmpty(), names[k] ?: k) { fields[k] = it }
                                }
                                Button({
                                    search = fields.filterValues { it.isNotBlank() }
                                    offset = 0
                                    filters = false
                                }) {
                                    Text("查询")
                                }
                                TextButton({
                                    fields.clear()
                                    search = emptyMap()
                                    offset = 0
                                    filters = false
                                }) {
                                    Text("清空条件")
                                }
                            }
                        }
                    else
                        Column {
                            TextButton({ filters = true }) { Text("筛选对话") }
                            Loaded(
                                s,
                                search to offset,
                                {
                                    fetch(
                                        "api/admin/conversations",
                                        search +
                                            mapOf("offset" to offset.toString(), "limit" to "25"),
                                        story = true,
                                    )
                                },
                            ) { j, _ ->
                                val total = j.optInt("total")
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    TextButton({ offset -= 25 }, enabled = offset > 0) {
                                        Text("上一页")
                                    }
                                    Text("共 $total 条")
                                    TextButton({ offset += 25 }, enabled = offset + 25 < total) {
                                        Text("下一页")
                                    }
                                }
                                LazyColumn(
                                    contentPadding = PaddingValues(12.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    items(j.list("conversations")) { c ->
                                        Panel {
                                            MenuItem(
                                                s,
                                                c.str("title").ifBlank { "未命名对话" },
                                                "transcript",
                                                c.id,
                                            )
                                            Text(
                                                c.str("username") +
                                                    " · " +
                                                    stamp(c.str("updated_at")),
                                                color = Muted,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                }
                "transcript" ->
                    Loaded(s, p.id, { fetch("api/admin/conversations/" + p.id, story = true) }) {
                        j,
                        _ ->
                        LazyColumn(
                            contentPadding = PaddingValues(12.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            item { Panel { Details(j.obj("conversation")) } }
                            items(j.list("messages")) { m ->
                                Panel {
                                    Text(
                                        m.str("role") + " · " + stamp(m.str("created_at")),
                                        color = Ink,
                                    )
                                    RichText(m.str("content"), s)
                                    if (m.str("sources").isNotBlank())
                                        SelectionContainer { Text(m.str("sources"), color = Muted) }
                                }
                            }
                            items(j.list("attachments")) { file -> Panel { Details(file) } }
                        }
                    }
            }
    }
}

@Composable
fun Queues(s: Session) {
    Loaded(
        s,
        "queue",
        {
            val data = admin()
            json(
                "stats" to fetch("api/queue/stats"),
                "failed" to fetch("api/queue/failed").optJSONArray("data"),
                "paused" to data.optJSONArray("pausedQueues"),
                "known" to data.optJSONArray("knownQueues"),
            )
        },
    ) { data, reload ->
        val queues = data.obj("stats").obj("queues")
        val paused = data.ids("paused")
        Form {
            Panel {
                Details(data.obj("stats").obj("totals"))
                TextButton(reload) { Text("刷新状态") }
                Command(s, "重试全部失败任务") {
                    s.api.fetch("api/queue/failed/retry", body = J())
                    reload()
                }
            }
            (data.ids("known") + paused + queues.keysList()).forEach { name ->
                Panel {
                    Text(name, fontWeight = FontWeight.Bold)
                    Details(queues.obj(name))
                    Command(s, if (name in paused) "继续队列" else "暂停队列") {
                        s.api.fetch(
                            "api/queue/pause",
                            body = json("queue" to name, "paused" to (name !in paused)),
                        )
                        reload()
                    }
                }
            }
            data.list("failed").forEach { job ->
                Panel {
                    Details(job)
                    val path = "api/queue/failed/" + job.id
                    Row {
                        Command(s, "重试") {
                            s.api.fetch("$path/retry", body = J())
                            reload()
                        }
                        Command(s, "删除任务") {
                            s.api.fetch(path, method = "DELETE")
                            reload()
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun Statistics(s: Session) {
    Loaded(s, "stats", { fetch("api/statistics", mapOf("period" to "lifetime")) }) { j, _ ->
        var model by remember { mutableStateOf("users") }
        var start by remember { mutableStateOf(LocalDate.now().minusDays(6).toString()) }
        var end by remember { mutableStateOf(LocalDate.now().toString()) }
        var points by remember { mutableStateOf(J()) }
        Form {
            Panel {
                Details(j)
                val labels = mapOf("users" to "茶友", "discussions" to "讨论", "posts" to "帖子")
                Row {
                    labels.forEach { (k, v) ->
                        FilterChip(
                            k == model,
                            {
                                model = k
                                points = J()
                            },
                            { Text(v) },
                        )
                    }
                }
                Field(start, "开始日期 YYYY-MM-DD") { start = it }
                Field(end, "结束日期 YYYY-MM-DD") { end = it }
                Button({
                    s.act {
                        val zone = ZoneId.systemDefault()
                        val begin = LocalDate.parse(start).atStartOfDay(zone).toEpochSecond()
                        val finish =
                            LocalDate.parse(end).plusDays(1).atStartOfDay(zone).toEpochSecond()
                        require(begin < finish) { "请检查日期顺序" }
                        points =
                            s.api.fetch(
                                "api/statistics",
                                mapOf(
                                    "period" to "custom",
                                    "model" to model,
                                    "dateRange[start]" to begin.toString(),
                                    "dateRange[end]" to finish.toString(),
                                ),
                            )
                    }
                }) {
                    Text("查看趋势")
                }
            }
            Panel {
                points
                    .keysList()
                    .mapNotNull { it.toLongOrNull() }
                    .sorted()
                    .forEach { t ->
                        Text(
                            java.time.Instant.ofEpochSecond(t)
                                .atZone(ZoneId.systemDefault())
                                .toLocalDate()
                                .toString() + "   " + points.str(t.toString())
                        )
                    }
            }
        }
    }
}

@Composable
fun SiteAssets(s: Session, pwa: Boolean) {
    var result by remember { mutableStateOf(J()) }
    Loaded(s, pwa, { if (pwa) fetch("api/pwa/settings") else J() }) { j, reload ->
        Form {
            val assets =
                if (pwa)
                    j.ids("sizes")
                        .ifEmpty { setOf("48", "72", "96", "144", "196", "256", "512") }
                        .map { Triple("网页图标 $it px", "pwa/logo/$it", "pwa-icon-" + it + "x" + it) }
                else
                    mapOf(
                            "logo" to "站点标志",
                            "logo-dark-mode" to "深色标志",
                            "email-logo" to "邮件标志",
                            "favicon" to "网站图标",
                            "seo_social_media_image" to "分享图片",
                            "fof/watermark" to "水印",
                        )
                        .map { (k, v) ->
                            Triple(v, k, if (k == "fof/watermark") "fof-watermark" else k)
                        }
            if (pwa)
                Panel {
                    j.list("status_messages").forEach { Details(it) }
                    Upload(
                        s,
                        "上传 Firebase 配置",
                        "api/pwa/firebase-config",
                        "file",
                        "application/json",
                    ) {
                        reload()
                    }
                    Command(s, "重置推送密钥", question = "重置后现有推送订阅需要重新注册，继续？") {
                        s.api.fetch("api/reset_vapid", body = J())
                        reload()
                    }
                }
            else
                Panel {
                    Upload(s, "检测文件类型", "api/fof/upload/inspect-mime", "files[]", "*/*") {
                        result = it
                    }
                    Details(result)
                    Details(result.obj("data").a)
                    MenuItem(s, "附件上传规则", "config", "fof-upload.")
                }
            assets.forEach { (name, path, field) ->
                Panel {
                    Text(name)
                    Row {
                        Upload(s, "上传", "api/$path", field) { reload() }
                        Command(s, "移除", question = "移除$name？") {
                            s.api.fetch("api/$path", method = "DELETE")
                            reload()
                        }
                    }
                }
            }
            if (!pwa)
                for (i in 1..3) Panel {
                    Upload(s, "上传第 $i 名图片", "api/fof/gamification/topimage$i", "file")
                    Command(s, "移除第 $i 名图片") {
                        s.api.fetch(
                            "api/settings",
                            body = json("fof-gamification.topimage" + i + "_path" to ""),
                        )
                    }
                }
        }
    }
}

@Composable
fun Maintenance(s: Session) {
    var status by remember { mutableStateOf(J()) }
    Form {
        Panel {
            Command(s, "清空站点缓存") { s.api.fetch("api/cache", method = "DELETE") }
            Command(s, "同步已弃用扩展") { s.api.fetch("api/extensions/abandoned/sync", body = J()) }
            Command(s, "将点赞转换为投票") { s.api.fetch("api/fof/gamification/convert", body = J()) }
            TextButton({ s.act { s.notice = s.api.sitemap() } }) { Text("检查站点地图") }
            Command(s, "重建站点地图") { s.api.fetch("api/fof-sitemap/build", method = "DELETE") }
            Command(s, "重建搜索索引") { s.api.fetch("api/opensearch/rebuild", body = J()) }
            TextButton({ s.act { status = s.api.fetch("api/opensearch/status") } }) {
                Text("检查搜索连接")
            }
            Details(status)
        }
        Panel {
            Text("扩展排查会临时改变全站可用扩展，结束时请还原。", color = Muted)
            listOf("开始排查", "仍然出现", "已经消失", "结束排查并还原").forEachIndexed { i, label ->
                Command(s, label) {
                    status =
                        s.api.fetch(
                            "api/extension-bisect",
                            body = json("issue" to if (i == 3) null else i != 2, "end" to (i == 3)),
                        )
                }
            }
            if (status.has("enabled")) Text(status.ids("enabled").joinToString())
        }
        Panel {
            Text("站点公告")
            Loaded(s, "news", { fetch("api/flarum/announcements", mapOf("bust" to "1")) }) { j, _ ->
                j.list("data").forEach { news ->
                    Details(news)
                    TextButton({ s.open(news.str("url")) }) { Text("查看原文") }
                }
            }
        }
    }
}
