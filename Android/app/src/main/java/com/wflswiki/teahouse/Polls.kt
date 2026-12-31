package com.wflswiki.teahouse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import java.time.*
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject as J

@Composable
fun PollDirectory(s: Session, p: Page) {
    val groups = p.kind == "groupsPoll"
    val path = if (groups) "poll_groups" else "polls"
    var name by remember { mutableStateOf("") }
    var rev by remember { mutableIntStateOf(0) }
    if (p.id.isNotBlank()) {
        Loaded(
            s,
            p.id,
            {
                fetch(
                    "api/$path/" + p.id,
                    mapOf("include" to if (groups) "polls" else "options,myVotes"),
                )
            },
        ) { j, reload ->
            val d = remember(j) { Doc(j) }
            val a = d.data.a
            Form {
                if (!groups) Panel { PollBox(s, Record(d.data, d), reload) }
                else {
                    Panel {
                        var label by remember { mutableStateOf(a.str("name")) }
                        if (a.yes("canEdit")) {
                            Field(label, "投票组名称") { label = it }
                            Command(s, "保存组名", label.isNotBlank()) {
                                s.api.patch(path, p.id, json("name" to label))
                                reload()
                            }
                        }
                        if (a.yes("canDelete"))
                            Command(s, "删除投票组") {
                                s.api.fetch("api/$path/" + p.id, method = "DELETE")
                                s.back()
                            }
                        if (a.yes("canEdit") && s.permissions.yes("canStartGlobalPolls"))
                            MenuItem(s, "在组内发起投票", "editPoll", extra = p.id)
                    }
                    d.related(d.data, "polls").forEach { v ->
                        Panel { MenuItem(s, v.a.str("question"), "polls", v.id) }
                    }
                }
            }
        }
        return
    }
    Column {
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp)) {
            if (!groups && s.permissions.yes("canStartGlobalPolls"))
                TextButton({ s.go("editPoll", "发起投票") }) { Text("发起投票") }
            if (
                !groups &&
                    (s.permissions.yes("canViewPollGroups") ||
                        s.permissions.yes("canStartPollGroup"))
            )
                TextButton({ s.go("groupsPoll", "投票组") }) { Text("投票组") }
            Tool(Icons.Default.Refresh, "刷新") { rev++ }
        }
        if (groups && s.permissions.yes("canStartPollGroup"))
            Row(
                Modifier.padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.weight(1f)) { Field(name, "新投票组名称") { name = it } }
                Command(s, "创建", name.isNotBlank()) {
                    s.api.fetch("api/poll_groups", body = row(path, json("name" to name.trim())))
                    name = ""
                    rev++
                }
            }
        Pages(
            s,
            path,
            if (groups) mapOf("sort" to "-createdAt") else mapOf("include" to ""),
            rev,
        ) { r ->
            if (groups || r.a.yes("isGlobal"))
                Panel {
                    MenuItem(s, r.a.str(if (groups) "name" else "question"), p.kind, r.id)
                    if (r.a.yes("isDraft"))
                        Text("草稿  " + stamp(r.a.str("scheduledPublishAt")), color = Muted)
                }
        }
    }
}

@Composable
fun PollTools(s: Session, r: Record, reload: () -> Unit) {
    val a = r.a
    val path = "api/polls/" + r.id
    var schedule by remember { mutableStateOf("") }
    var show by remember { mutableStateOf(false) }
    suspend fun publish(body: J = J(), action: String = "publish") {
        s.api.fetch("$path/$action", body = json("data" to json("attributes" to body)))
        reload()
    }
    if (a.str("imageUrl").startsWith("https://"))
        AsyncImage(a.str("imageUrl"), a.str("imageAlt"), Modifier.heightIn(max = 220.dp))
    if (a.str("subtitle").isNotBlank()) Text(a.str("subtitle"))
    Text(
        when {
            a.yes("hasEnded") -> "投票已结束"
            a.yes("isDraft") -> "草稿  " + stamp(a.str("scheduledPublishAt"))
            a.yes("publicPoll") -> "公开投票"
            else -> "匿名投票"
        },
        color = Muted,
        fontSize = 13.sp,
    )
    if (
        listOf("canSeeVoters", "canPublish", "canUnpublish", "canDelete", "canEdit").any {
            a.yes(it)
        }
    ) {
        TextButton({ show = !show }) { Text(if (show) "收起操作" else "投票操作") }
        if (show) {
            if (a.yes("canEdit")) MenuItem(s, "编辑投票", "editPoll", r.id, r)
            if (a.yes("canSeeVoters")) MenuItem(s, "投票人", "voters", r.id)
            if (a.yes("canPublish")) {
                Command(s, "立即发布") { publish() }
                Field(schedule, "定时发布（本地时间 YYYY-MM-DD HH:mm）") { schedule = it }
                Command(s, "安排发布", schedule.isNotBlank()) {
                    publish(json("scheduledFor" to iso(schedule)))
                }
                if (a.str("scheduledPublishAt").isNotBlank())
                    Command(s, "取消定时") { publish(json("scheduledFor" to null)) }
            }
            if (a.yes("canUnpublish")) Command(s, "撤回发布") { publish(action = "unpublish") }
            if (a.yes("canDelete"))
                Command(s, "永久删除投票") {
                    s.api.fetch(path, method = "DELETE")
                    if (s.page?.kind == "polls" && s.page?.id == r.id) s.back() else reload()
                }
        }
    }
}

fun iso(value: String): String {
    val time =
        runCatching {
                LocalDateTime.parse(value.trim().replace(' ', 'T'))
                    .atZone(ZoneId.systemDefault())
                    .toInstant()
            }
            .getOrNull()
    require(time != null && time.isAfter(Instant.now())) { "请输入有效的未来时间" }
    return time.toString()
}

@Composable
fun Voters(s: Session, p: Page) {
    Loaded(
        s,
        p.id,
        { fetch("api/polls/" + p.id, mapOf("include" to "votes.user,votes.option")) },
    ) { j, _ ->
        val d = remember(j) { Doc(j) }
        if (!d.data.a.yes("canSeeVoters")) Hint("无权查看投票人")
        else
            Form {
                Panel {
                    d.related(d.data, "votes").forEach { v ->
                        Text(d.single(v).name + " · " + d.single(v, "option").a.str("answer"))
                    }
                }
            }
    }
}

data class Choice(val id: String = "", val value: String = "", val image: String = "")

@Composable
fun PollEditor(s: Session, p: Page, attach: ((J) -> Unit)? = null) {
    val onPost=p.kind=="postPoll"
    val initial = remember { if (attach != null && p.extra.isNotBlank()) J(p.extra) else J() }
    val r = p.row
    val a = r?.a ?: initial
    val edit = r != null
    var question by remember { mutableStateOf(a.str("question")) }
    var sub by remember { mutableStateOf(a.str("subtitle")) }
    var cover by remember { mutableStateOf(a.str("image").ifBlank { a.str("pollImage") }) }
    var alt by remember { mutableStateOf(a.str("imageAlt")) }
    var options by remember {
        mutableStateOf(
            r?.doc?.related(r.item, "options")?.map {
                Choice(
                    it.id,
                    it.a.str("answer"),
                    if (it.a.yes("isImageUpload")) it.a.str("imageUrl").substringAfterLast('/')
                    else it.a.str("imageUrl"),
                )
            }
                ?: initial
                    .list("options")
                    .map { Choice(value = it.str("answer"), image = it.str("imageUrl")) }
                    .ifEmpty { listOf(Choice(), Choice()) }
        )
    }
    var group by remember {
        mutableStateOf(
            if (attach != null) ""
            else p.extra.ifBlank { r?.item?.rel("pollGroup")?.obj("data")?.id.orEmpty() }
        )
    }
    var draft by remember { mutableStateOf(false) }
    var shared by remember { mutableStateOf(a.yes("publicPoll")) }
    var hide by remember { mutableStateOf(a.yes("hideVotes")) }
    var change by remember { mutableStateOf(!a.has("allowChangeVote") || a.yes("allowChangeVote")) }
    var max by remember { mutableStateOf(a.optInt("maxVotes", 1).coerceAtLeast(1).toString()) }
    var end by remember { mutableStateOf("") }
    var clearEnd by remember { mutableStateOf(false) }
    val images = s.permissions.yes("canUploadPollImages")
    Form {
        Panel {
            Field(question, "问题") { question = it }
            Field(sub, "补充说明") { sub = it }
            Field(cover, "封面地址或文件名") { cover = it }
            Field(alt, "图片描述") { alt = it }
            if (images)
                Upload(s, "上传封面", "api/polls/pollImage", "pollImage") { cover = it.str("fileName") }
        }
        Panel {
            options.forEachIndexed { i, opt ->
                fun replace(v: Choice) {
                    options = options.toMutableList().apply { set(i, v) }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) {
                        Field(opt.value, "选项 " + (i + 1)) { replace(opt.copy(value = it)) }
                    }
                    if (options.size > 2)
                        Tool(Icons.Default.Delete, "移除选项") {
                            options = options.filterIndexed { n, _ -> n != i }
                        }
                }
                Field(opt.image, "选项图片（选填）") { replace(opt.copy(image = it)) }
                if (images)
                    Upload(s, "上传选项图", "api/polls/pollOptionImage", "pollOptionImage") {
                        replace(opt.copy(image = it.str("fileName")))
                    }
            }
            if (options.size < s.permissions.optInt("pollMaxOptions", 10))
                TextButton({ options = options + Choice() }) { Text("添加选项") }
        }
        Panel {
            Field(max, "最多可选项数") { max = it }
            Toggle("公开投票人", shared) { shared = it }
            Toggle("允许改票", change) { change = it }
            Toggle("隐藏结果", hide) { hide = it }
            if (a.str("endDate").isNotBlank())
                Toggle("移除截止时间 · " + stamp(a.str("endDate")), clearEnd) { clearEnd = it }
            if (!clearEnd) Field(end, "截止时间（选填，YYYY-MM-DD HH:mm）") { end = it }
            if (!edit && attach == null && !onPost) Toggle("保存为草稿", draft) { draft = it }
            if (
                attach == null && !onPost &&
                    (!edit || a.yes("isGlobal")) &&
                    s.permissions.yes("canViewPollGroups")
            )
                Loaded(s, "groups", { json("data" to JSONArray(allRows("poll_groups"))) }) { j, _ ->
                    Text("投票组")
                    LazyRow {
                        items(j.list("data").filter{it.a.yes("canEdit")}) { g ->
                            FilterChip(
                                group == g.id,
                                { group = if (group == g.id) "" else g.id },
                                { Text(g.a.str("name")) },
                            )
                        }
                    }
                }
        }
        Command(
            s,
            if (attach != null) "添加到讨论" else if (edit) "保存投票" else if (draft) "保存草稿" else "发布投票",
            question.isNotBlank() &&
                options.size >= 2 &&
                options.all { it.value.trim().length in 1..255 } &&
                options.map { it.value.trim() }.distinct().size == options.size &&
                max.toIntOrNull() in 1..options.size,
            announce = attach == null,
        ) {
            val list =
                options.map { opt ->
                    val v = json("answer" to opt.value.trim())
                    if (opt.image.isNotBlank()) v.put("imageUrl", opt.image)
                    if (edit)
                        json("attributes" to v).apply { if (opt.id.isNotBlank()) put("id", opt.id) }
                    else v
                }
            val attrs =
                json(
                    "question" to question.trim(),
                    "options" to JSONArray(list),
                    "maxVotes" to max.toInt(),
                    "allowMultipleVotes" to (max.toInt() > 1),
                    "publicPoll" to shared,
                    "allowChangeVote" to change,
                    "hideVotes" to hide,
                )
            mapOf("subtitle" to sub, "pollImage" to cover, "imageAlt" to alt).forEach { (k, v) ->
                if (edit || v.isNotBlank()) attrs.put(k, v)
            }
            if (clearEnd) attrs.put("endDate", false)
            else if (end.isNotBlank()) attrs.put("endDate", iso(end))
            if (attach != null) {
                if (end.isBlank() && !clearEnd && a.str("endDate").isNotBlank())
                    attrs.put("endDate", a.str("endDate"))
                attach(attrs)
                return@Command
            }
            val rel = if (group.isBlank()) J() else json("pollGroup" to one("poll_groups", group))
            if(onPost)s.api.fetch("api/polls",body=row("polls",attrs,json("post" to one("posts",p.id))))
            else if (edit) s.api.patch("polls", p.id, attrs, rel)
            else s.api.fetch("api/polls", body = row("polls", attrs.put("isDraft", draft), rel))
            s.change()
            s.back()
        }
    }
}
