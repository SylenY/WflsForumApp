package com.wflswiki.teahouse

import android.content.Intent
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
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject as J
import org.jsoup.Jsoup

data class Filter(val board: String, val text: String, val sort: String, val follow: Boolean) {
    fun query() = buildMap {
        put("include", "user,tags,firstPost")
        put("page[limit]", "20")
        put("page[offset]", "0")
        if (board.isNotEmpty()) put("filter[tag]", board)
        if (text.isNotBlank()) put("filter[q]", text.trim())
        if (sort.isNotEmpty()) put("sort", sort)
        if (follow) put("filter[subscription]", "following")
    }
}

data class FeedData(val rows: List<Record>, val next: Map<String, String>?, val time: Long)

class FeedStore {
    var board by mutableStateOf("")
    var search by mutableStateOf("")
    var sort by mutableStateOf("")
    var following by mutableStateOf(false)
    private val pages = linkedMapOf<Filter, FeedData>()

    fun clear() {
        pages.clear()
    }

    fun reset() {
        clear()
        board = ""
        search = ""
        sort = ""
        following = false
    }

    operator fun get(key: Filter) = pages[key]

    fun fresh(key: Filter, now: Long) =
        pages[key]?.let { now - it.time in 0L until 120000L } == true

    fun save(key: Filter, doc: Doc, append: Boolean, now: Long): FeedData {
        val old = pages[key].takeIf { append }
        val rows = (old?.rows.orEmpty() + doc.rows.map { Record(it, doc) }).distinctBy { it.id }
        val data =
            FeedData(
                rows,
                doc.next?.takeIf { doc.rows.isNotEmpty() && it != old?.next },
                old?.time ?: now,
            )
        pages.remove(key)
        pages[key] = data
        if (pages.size > 12) pages.remove(pages.keys.first())
        return data
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Feed(s: Session) {
    val f = s.feed
    val key = Filter(f.board, f.search, f.sort, f.following)
    val revision = s.revision
    var data by remember(key, revision) { mutableStateOf(f[key]) }
    var error by remember(key) { mutableStateOf("") }
    var loading by remember { mutableStateOf(false) }
    var request by remember(key, revision) { mutableIntStateOf(0) }
    var append by remember(key, revision) { mutableStateOf(false) }
    val sort =
        linkedMapOf(
            "" to "默认排序",
            "-lastPostedAt" to "最近活跃",
            "-createdAt" to "最新发布",
            "createdAt" to "最早发布",
            "-commentCount" to "回复最多",
        )
    val list = rememberLazyListState()
    val focus = LocalFocusManager.current
    LaunchedEffect(key, revision, request) {
        if (request == 0 && f.fresh(key, System.currentTimeMillis())) {
            loading = false
            return@LaunchedEffect
        }
        loading = true
        error = ""
        try {
            if (f.search.isNotEmpty() && request == 0) delay(340)
            val doc =
                Doc(
                    s.api.fetch(
                        "api/discussions",
                        key.query() + if (append) data?.next.orEmpty() else emptyMap(),
                    )
                )
            if (isActive && revision == s.revision)
                data = f.save(key, doc, append, System.currentTimeMillis())
            if (!append) list.requestScrollToItem(0)
        } catch (e: Exception) {
            if (isActive) error = e.notice()
        } finally {
            loading = false
        }
    }
    Column {
        Row(Modifier.padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                f.search,
                { f.search = it },
                Modifier.weight(1f),
                singleLine = true,
                placeholder = { Text("搜索讨论") },
                leadingIcon = { Icon(Icons.Default.Search, null) },
                trailingIcon = {
                    if (f.search.isNotEmpty()) Tool(Icons.Default.Close, "清空") { f.search = "" }
                },
                shape = RoundedCornerShape(18.dp),
            )
            More(
                sort
                    .map { (value, label) ->
                        (if (value == f.sort) "✓ " else "") + label to { f.sort = value }
                    }
                    .toMap()
            )
        }
        LazyRow(
            contentPadding = PaddingValues(horizontal = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            item {
                FilterChip(
                    f.board.isEmpty() && !f.following,
                    {
                        f.board = ""
                        f.following = false
                        focus.clearFocus()
                    },
                    { Text("全部") },
                )
            }
            if (s.signed)
                item { FilterChip(f.following, { f.following = !f.following }, { Text("关注") }) }
            items(s.boards.filter { it.a.str("slug").isNotBlank() }) { tag ->
                val slug = tag.a.str("slug")
                FilterChip(
                    f.board == slug,
                    {
                        f.board = if (f.board == slug) "" else slug
                        focus.clearFocus()
                    },
                    { Text(tag.a.str("name")) },
                )
            }
        }
        PullToRefreshBox(
            loading && !append,
            {
                append = false
                request++
            },
            Modifier.weight(1f),
        ) {
            LazyColumn(
                Modifier.fillMaxSize(),
                list,
                contentPadding = PaddingValues(12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(data?.rows.orEmpty(), key = { it.id }) { TopicCard(s, it) }
                item {
                    when {
                        error.isNotEmpty() -> Hint(error, "重试") { request++ }
                        loading && append -> LinearProgressIndicator(Modifier.fillMaxWidth())
                        !loading && data?.rows.isNullOrEmpty() -> Hint("没有找到讨论")
                        data?.next != null && !loading ->
                            Hint("", "加载更多帖子") {
                                append = true
                                request++
                            }
                    }
                }
            }
        }
    }
}

@Composable
fun TopicCard(s: Session, r: Record) {
    val a = r.a
    Panel(
        Modifier.clip(RoundedCornerShape(18.dp)).clickable { s.thread(r.id, a.str("title"), r) }
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            Avatar(r.user, 30)
            Text(r.user.name, Modifier.weight(1f), maxLines = 1, color = Muted, fontSize = 14.sp)
            Text(stamp(a.str("lastPostedAt")), fontSize = 12.sp, color = Muted)
        }
        Text(
            (if (a.yes("isSticky")) "置顶 · " else "") + a.str("title"),
            fontSize = 18.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 3,
            overflow = TextOverflow.Ellipsis,
        )
        if (s.events.typingTopics[r.id] == true) Text("有人正在回复…", color = Ink, fontSize = 12.sp)
        val preview =
            plain(
                a.str("firstPostExcerpt").ifBlank {
                    r.doc.single(r.item, "firstPost").a.str("contentHtml")
                }
            )
        if (preview.isNotBlank())
            Text(
                preview,
                color = Muted,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                fontSize = 14.sp,
            )
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                r.doc.related(r.item, "tags").joinToString(" · ") { it.a.str("name") },
                Modifier.weight(1f),
                color = Ink,
                fontSize = 13.sp,
                maxLines = 1,
            )
            if (a.yes("isLocked"))
                Icon(Icons.Default.Lock, "已锁定", Modifier.size(16.dp), tint = Muted)
            Text(
                "  " + (a.optInt("commentCount") - 1).coerceAtLeast(0) + " 回复",
                color = Muted,
                fontSize = 13.sp,
            )
        }
    }
}

@Composable
fun ThreadScreen(s: Session, p: Page) {
    var topic by remember { mutableStateOf(p.row) }
    var refresh by remember { mutableIntStateOf(0) }
    var error by remember { mutableStateOf("") }
    var pending by remember { mutableStateOf<Pair<String, () -> Unit>?>(null) }
    var edit by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    fun update(a: J) {
        s.act {
            s.api.patch("discussions", p.id, a)
            s.change()
            refresh++
        }
    }
    LaunchedEffect(refresh, s.revision) {
        try {
            val doc = Doc(s.api.fetch("api/discussions/" + p.id, mapOf("include" to "user,tags")))
            topic = Record(doc.data, doc)
            error = ""
        } catch (e: Exception) {
            if (isActive) error = e.notice()
        }
    }
    if (error.isNotEmpty()) {
        Hint(error, "重试") { refresh++ }
        return
    }
    val r = topic ?: return Hint("正在打开讨论…")
    val a = r.a
    val activity = s.events.activity[r.id] ?: 0
    var seen by remember(r.id) { mutableIntStateOf(activity) }
    Column {
        if (activity > seen)
            TextButton({
                seen = activity
                refresh++
            }) {
                Text("讨论有更新，点击刷新")
            }
        if (a.yes("canViewWhoTypes") && s.events.writer.isNotBlank())
            Text(s.events.writer + " 正在回复…", color = Ink)
        Row(Modifier.padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                a.str("title"),
                Modifier.weight(1f),
                maxLines = 3,
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
            )
            Tool(Icons.Default.Refresh, "刷新") { refresh++ }
            More(
                buildMap<String, () -> Unit> {
                    put("分享讨论") {
                        context.startActivity(
                            Intent.createChooser(
                                Intent(Intent.ACTION_SEND)
                                    .setType("text/plain")
                                    .putExtra(Intent.EXTRA_TEXT, FORUM + "/d/" + p.id),
                                null,
                            )
                        )
                    }
                    if (s.signed) {
                        listOf("follow" to "关注", "ignore" to "忽略").forEach { (value, label) ->
                            val active = a.str("subscription") == value
                            put((if (active) "取消" else "") + label) {
                                update(json("subscription" to if (active) null else value))
                            }
                        }
                        if (a.optInt("lastPostNumber") > 0)
                            put("标记已读") {
                                update(json("lastReadPostNumber" to a.optInt("lastPostNumber")))
                            }
                    }
                    if (a.yes("canTag")) put("修改标签") { s.go("editTags", "修改标签", r.id, r) }
                    if (s.permissions.yes("canConfigureSeo"))
                        put("页面元数据") { s.go("seo", "页面元数据", "discussions-" + r.id) }
                    if (a.yes("canRename")) put("修改标题") { edit = a.str("title") }
                    if (a.yes("canLock"))
                        put(if (a.yes("isLocked")) "解锁" else "锁定") {
                            update(json("isLocked" to !a.yes("isLocked")))
                        }
                    if (a.yes("canSticky")) {
                        if (a.yes("isSticky")) put("取消置顶") { update(json("isSticky" to false)) }
                        put("板块置顶") { update(json("isSticky" to true, "stickyScope" to "tag")) }
                        put("全站置顶") { update(json("isSticky" to true, "stickyScope" to "global")) }
                    }
                    if (a.yes("canHide"))
                        put(if (a.yes("isHidden")) "恢复" else "隐藏") {
                            pending =
                                "确认更改讨论可见性？" to { update(json("isHidden" to !a.yes("isHidden"))) }
                        }
                    if (a.yes("canDelete"))
                        put("永久删除") {
                            pending =
                                "永久删除整篇讨论？" to
                                    {
                                        s.act {
                                            s.api.fetch(
                                                "api/discussions/" + p.id,
                                                method = "DELETE",
                                            )
                                            s.change()
                                            s.back()
                                        }
                                    }
                        }
                }
            )
        }
        Box(Modifier.weight(1f)) {
            Pages(
                s,
                "posts",
                buildMap {
                    put("filter[discussion]", p.id)
                    put("sort", "number")
                    put("include", "user,likes,polls.options,polls.myVotes")
                    put("page[limit]", "30")
                    if (p.extra.toIntOrNull() != null) put("page[near]", p.extra)
                },
                refresh + s.revision,
                "暂无回复",
            ) { post ->
                if (post.a.str("contentType") == "comment") PostCard(s, post, r) { refresh++ }
            }
        }
        if (!s.signed || a.yes("canReply"))
            Button(
                { if (s.signed) s.push(Page("reply", "回复讨论", p.id, r)) else s.login() },
                Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp),
            ) {
                Text(if (s.signed) "回复讨论" else "登录后回复")
            }
    }
    pending?.let { Confirm(it.first, { pending = null }, it.second) }
    if (edit != null)
        AlertDialog(
            { edit = null },
            text = { Field(edit.orEmpty(), "标题") { edit = it } },
            confirmButton = {
                TextButton(
                    {
                        update(json("title" to edit!!.trim()))
                        edit = null
                    },
                    enabled = !edit.isNullOrBlank(),
                ) {
                    Text("保存")
                }
            },
        )
}

@Composable
fun PostCard(s: Session, r: Record, topic: Record, reload: () -> Unit) {
    val a = r.a
    val liked = r.item.rel("likes").list("data").any { it.id == s.user.id }
    val html = a.str("contentHtml")
    val doc = remember(html) { Jsoup.parseBodyFragment(html, FORUM) }
    var confirm by remember { mutableStateOf("") }
    var details by remember { mutableStateOf("") }
    fun patch(values: J) {
        s.act {
            s.api.patch("posts", r.id, values)
            reload()
        }
    }
    Panel {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Avatar(r.user)
            Column(
                Modifier.weight(1f).clickable(
                    enabled = r.user.id.toLongOrNull()?.let { it > 0 } == true
                ) {
                    s.push(Page("member", r.user.name, r.user.id))
                }
            ) {
                Text(r.user.name, fontWeight = FontWeight.Bold)
                Text(stamp(a.str("createdAt")), color = Muted, fontSize = 12.sp)
            }
            Text("#" + a.str("number"), color = Ink)
            More(
                buildMap<String, () -> Unit> {
                    if (a.yes("canEdit") && a.has("content"))
                        put("编辑") { s.push(Page("edit", "编辑帖子", r.id, r, a.str("content"))) }
                    if(a.yes("canStartPoll"))put("添加投票"){s.go("postPoll","为帖子添加投票",r.id)}
                    if (a.yes("canFlag")) put("举报") { confirm = "举报" }
                    if (a.yes("canApprove") && !a.yes("isApproved"))
                        put("审核通过") { patch(json("isApproved" to true)) }
                    if (a.optInt("number") != 1) {
                        if (a.yes("canHide"))
                            put(if (a.yes("isHidden")) "恢复" else "隐藏") { confirm = "更改可见性" }
                        if (a.yes("canDelete")) put("永久删除") { confirm = "永久删除回复" }
                    }
                }
            )
        }
        SelectionContainer { Text(plain(html), lineHeight = 25.sp) }
        doc.select("[data-fof-upload-download-uuid]").forEach { node ->
            Download(
                s,
                node.attr("data-fof-upload-download-uuid"),
                node.selectFirst(".fof-upload-download-label")?.text() ?: "附件",
                r.id,
            )
        }
        doc.select("img:not(.emoji)")
            .map { it.absUrl("src") }
            .filter { it.startsWith("https://") }
            .distinct()
            .forEach { url ->
                AsyncImage(
                    url,
                    "帖子图片",
                    Modifier.fillMaxWidth()
                        .heightIn(max = 360.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .clickable { s.go("photo", "查看图片", url) },
                    contentScale = ContentScale.Fit,
                )
            }
        doc.select("a[href]").forEach { link ->
            val url = link.absUrl("href")
            if (url.startsWith("https://"))
                Text(link.text().ifBlank { url }, Modifier.clickable { s.open(url) }, color = Ink)
        }
        r.doc.related(r.item, "polls").forEach { PollBox(s, Record(it, r.doc), reload) }
        Row(
            Modifier.horizontalScroll(rememberScrollState()),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (a.yes("canLike") || a.optInt("likesCount") > 0)
                TextButton({ patch(json("isLiked" to !liked)) }, enabled = a.yes("canLike")) {
                    Text((if (liked) "已赞 " else "赞 ") + a.optInt("likesCount"))
                }
            if (a.yes("canVote"))
                listOf("up" to "赞同", "down" to "反对").forEach { (v, label) ->
                    val chosen = a.yes(if (v == "up") "hasUpvoted" else "hasDownvoted")
                    if (v == "up" || !s.permissions.yes("fof-gamification.upVotesOnly"))
                        TextButton({ patch(json("vote" to if (chosen) null else v)) }) {
                            Text((if (chosen) "取消" else "") + label)
                        }
                }
            if (a.yes("canSeeVotes")) Text(a.str("votes"))
            if (s.signed && topic.a.yes("canReply"))
                TextButton({
                    s.push(
                        Page(
                            "reply",
                            "引用回复",
                            topic.id,
                            topic,
                            plain(html).prependIndent("> ") + "\n\n",
                        )
                    )
                }) {
                    Text("引用")
                }
        }
    }
    if (confirm == "举报")
        AlertDialog(
            { confirm = "" },
            title = { Text("举报帖子") },
            text = { Field(details, "请说明原因", 3) { details = it } },
            confirmButton = {
                TextButton(
                    {
                        confirm = ""
                        s.act {
                            s.api.fetch(
                                "api/flags",
                                body =
                                    row(
                                        "flags",
                                        json("reason" to null, "reasonDetail" to details),
                                        json("post" to one("posts", r.id)),
                                    ),
                            )
                            s.notice = "已提交举报"
                        }
                    },
                    enabled = details.isNotBlank(),
                ) {
                    Text("提交")
                }
            },
        )
    else if (confirm.isNotBlank()) {
        val command = confirm
        Confirm("确认" + command + "？", { confirm = "" }) {
            if (command == "更改可见性") patch(json("isHidden" to !a.yes("isHidden")))
            else
                s.act {
                    s.api.fetch("api/posts/" + r.id, method = "DELETE")
                    s.change()
                    reload()
                }
        }
    }
}

@Composable
fun PollBox(s: Session, r: Record, reload: () -> Unit) {
    val a = r.a
    val options = r.doc.related(r.item, "options")
    val voted = r.doc.related(r.item, "myVotes").map { it.a.str("optionId") }.toSet()
    var selected by remember(r) { mutableStateOf(voted) }
    val max =
        if (a.yes("allowMultipleVotes")) a.optInt("maxVotes").takeIf { it > 0 } ?: options.size
        else 1
    val allowed =
        s.signed &&
            a.yes("canVote") &&
            !a.yes("hasEnded") &&
            (voted.isEmpty() || a.yes("canChangeVote"))
    Text(a.str("question"), fontWeight = FontWeight.Bold)
    PollTools(s, r, reload)
    options.forEach { opt ->
        if (opt.a.str("imageUrl").startsWith("https://"))
            AsyncImage(opt.a.str("imageUrl"), opt.a.str("answer"), Modifier.heightIn(max = 140.dp))
        FilterChip(
            opt.id in selected,
            {
                selected =
                    when {
                        opt.id in selected -> selected - opt.id
                        max == 1 -> setOf(opt.id)
                        selected.size < max -> selected + opt.id
                        else -> selected
                    }
            },
            {
                Text(
                    opt.a.str("answer") +
                        if (opt.a.has("voteCount")) " · " + opt.a.str("voteCount") + " 票" else ""
                )
            },
            enabled = allowed,
        )
    }
    if (allowed)
        Button(
            {
                s.act {
                    s.api.fetch(
                        "api/polls/" + r.id + "/votes",
                        body = json("data" to json("optionIds" to JSONArray(selected.toList()))),
                        method = "PATCH",
                    )
                    reload()
                }
            },
            enabled = selected.isNotEmpty() && selected != voted,
        ) {
            Text("提交投票")
        }
}

@Composable
fun Editor(s: Session, p: Page) {
    val new = p.kind == "write"
    val focus = LocalFocusManager.current
    var title by rememberSaveable { mutableStateOf("") }
    var content by
        rememberSaveable(stateSaver = TextFieldValue.Saver) {
            mutableStateOf(TextFieldValue(p.extra, TextRange(p.extra.length)))
        }
    val body = content.text
    var sheet by remember { mutableStateOf("") }
    var preview by remember { mutableStateOf(false) }
    fun insert(value: String) {
        content = content.wrap(value)
        sheet = ""
    }
    var primary by rememberSaveable {
        mutableStateOf(
            s.boards
                .firstOrNull { it.a.str("slug") == s.feed.board && it.a.yes("canStartDiscussion") }
                ?.id
                .orEmpty()
        )
    }
    var extras by rememberSaveable { mutableStateOf(listOf<String>()) }
    var poll by rememberSaveable { mutableStateOf("") }
    when (sheet) {
        "mention" -> EditorSheet("提及", { sheet = "" }) { MentionPicker(s, ::insert) }
        "files" -> EditorSheet("插入附件", { sheet = "" }) { Files(s, Page("files", "附件"), ::insert) }
        "poll" ->
            EditorSheet("讨论投票", { sheet = "" }) {
                PollEditor(s, Page("editPoll", "讨论投票", extra = poll)) {
                    poll = it.toString()
                    sheet = ""
                }
            }
    }
    val context = LocalContext.current
    val picker =
        rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
            if (uri != null)
                s.act {
                    val code =
                        s.api
                            .upload(context, uri)
                            .list("data")
                            .firstOrNull()
                            ?.a
                            ?.str("bbcode")
                            .orEmpty()
                    require(code.isNotBlank()) { "未收到附件链接" }
                    insert("\n" + code + "\n")
                }
        }
    Form {
        if (new) {
            Field(title, "标题") { title = it }
            Text("选择板块", fontWeight = FontWeight.Bold)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(
                    s.boards.filter { it.a.yes("isPrimary") && it.a.yes("canStartDiscussion") }
                ) { tag ->
                    FilterChip(primary == tag.id, { primary = tag.id }, { Text(tag.a.str("name")) })
                }
            }
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(
                    s.boards.filter { !it.a.yes("isPrimary") && it.a.yes("canAddToDiscussion") }
                ) { tag ->
                    FilterChip(
                        tag.id in extras,
                        { extras = if (tag.id in extras) extras - tag.id else extras + tag.id },
                        { Text(tag.a.str("name")) },
                    )
                }
            }
        }
        if (
            s.boards.any {
                it.a.str("slug") == "anonymous" &&
                    (it.id == primary ||
                        p.row?.doc?.related(p.row.item, "tags")?.any { tag -> tag.id == it.id } ==
                            true)
            }
        )
            Text("普通读者只能看到匿名身份，管理人员可以查看真实身份。", color = Muted)
        if (preview)
            Panel {
                Text("正文预览", color = Muted)
                RichText(body, s)
            }
        else
            OutlinedTextField(
                content,
                {
                    if (p.kind == "reply" && it.text != content.text && it.text.isNotBlank())
                        s.events.typed(p.id)
                    content = it
                },
                Modifier.fillMaxWidth(),
                minLines = 7,
                label = { Text("正文") },
            )
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            TextButton({ preview = !preview }) { Text(if (preview) "继续编辑" else "预览") }
            if (!preview) {
                TextButton({
                    focus.clearFocus(force = true)
                    sheet = "mention"
                }) {
                    Text("提及")
                }
                if (s.permissions.yes("fof-upload.canUpload"))
                    TextButton({ picker.launch("*/*") }) { Text("上传附件") }
                if (
                    s.permissions.yes("fof-upload.canUpload") ||
                        s.permissions.yes("fof-upload.canDownload")
                )
                    TextButton({
                        focus.clearFocus(force = true)
                        sheet = "files"
                    }) {
                        Text("附件库")
                    }
                if ((new && s.permissions.yes("canStartPolls")) || (p.kind=="reply"&&p.row?.a?.yes("canStartPoll")==true))
                    TextButton({
                        focus.clearFocus(force = true)
                        sheet = "poll"
                    }) {
                        Text(if (poll.isBlank()) "添加投票" else "编辑投票")
                    }
            }
        }
        if (!preview)
            Row(Modifier.horizontalScroll(rememberScrollState())) {
                Formatting { left, right, sample -> content = content.wrap(left, right, sample) }
            }
        if (poll.isNotBlank())
            Panel {
                Text(J(poll).str("question"))
                TextButton({ poll = "" }) { Text("移除投票") }
            }
        Button(
            {
                s.act {
                    val attrs = json("content" to body.trim())
                    if (poll.isNotBlank()) attrs.put("poll", J(poll))
                    when (p.kind) {
                        "write" -> {
                            attrs.put("title", title.trim())
                            val result =
                                s.api.fetch(
                                    "api/discussions",
                                    body =
                                        row(
                                            "discussions",
                                            attrs,
                                            json(
                                                "tags" to
                                                    json(
                                                        "data" to
                                                            JSONArray(
                                                                (listOf(primary) + extras).map {
                                                                    ref("tags", it)
                                                                }
                                                            )
                                                    )
                                            ),
                                        ),
                                )
                            s.back()
                            s.thread(result.obj("data").id, title)
                        }
                        "reply" -> {
                            s.api.fetch(
                                "api/posts",
                                body =
                                    row(
                                        "posts",
                                        attrs,
                                        json("discussion" to one("discussions", p.id)),
                                    ),
                            )
                            s.back()
                        }
                        else -> {
                            s.api.patch("posts", p.id, attrs)
                            s.back()
                        }
                    }
                    s.change()
                    s.notice = "已提交"
                }
            },
            Modifier.fillMaxWidth(),
            enabled =
                !s.busy &&
                    body.isNotBlank() &&
                    (!new || (title.isNotBlank() && primary.isNotBlank())),
        ) {
            Text(if (new) "发布讨论" else "提交")
        }
    }
}
