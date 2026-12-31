package com.wflswiki.teahouse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject as J

private val protectedSetting =
    Regex(
        "(?i)secret|token|password|private|api.?key|credential|awsS3Key|qiniuKey|vapid|firebase|smtp.*key"
    )

@Composable
fun Configuration(s: Session, prefix: String, payload: J, reload: () -> Unit) {
    val settings = payload.obj("settings")
    val mail = prefix == "mail_"
    var q by rememberSaveable { mutableStateOf("") }
    val pending = remember { mutableStateMapOf<String, String>() }
    var drivers by remember { mutableStateOf(J()) }
    LaunchedEffect(mail) {
        if (mail)
            try {
                drivers = s.api.fetch("api/mail/settings").obj("data").a.obj("fields")
            } catch (e: Exception) {
                if (isActive) s.notice = e.notice()
            }
    }
    val driver = pending["mail_driver"] ?: settings.str("mail_driver")
    val extra =
        drivers.obj(driver).keysList().map { if (it.startsWith("mail_")) it else "mail_$it" }
    val keys =
        (settingNames.keys +
                settings.keysList() +
                payload.obj("searchDrivers").keysList().map { "search_driver_$it" } +
                extra +
                listOf(
                    "fof-upload.mimeTypes",
                    "seo_dofollow_domains",
                    "seo_noindex_tags",
                    "seo_post_crawler",
                ))
            .filter { k ->
                k.startsWith(prefix) &&
                    k != "extensions_enabled" &&
                    !k.endsWith("_path") &&
                    (k.contains(q, true) || settingNames[k]?.first.orEmpty().contains(q, true))
            }
    Column(Modifier.padding(horizontal = 12.dp)) {
        Field(q, "查找设置") { q = it }
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            Command(s, "保存修改（" + pending.size + "）", pending.isNotEmpty()) {
                val changes = J(pending.toMap())
                if (changes.has("color_scheme") && !changes.has("allow_user_color_scheme"))
                    changes.put(
                        "allow_user_color_scheme",
                        if (changes.str("color_scheme") == "auto") "1" else "0",
                    )
                if (changes.has("fof-upload.mimeTypes")) J(changes.str("fof-upload.mimeTypes"))
                s.api.fetch("api/settings", body = changes)
                reload()
            }
            TextButton({ pending.clear() }, enabled = pending.isNotEmpty()) { Text("撤销修改") }
            if (mail)
                Command(s, "发送测试邮件", pending.isEmpty()) { s.api.fetch("api/mail/test", body = J()) }
        }
        if (mail && drivers.length() > 0)
            Text("可选驱动 " + drivers.keysList().joinToString(), color = Muted)
        LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            items(keys, key = { it }) { k ->
                val (title, kind) = settingNames[k] ?: Pair(k, "")
                val secret = kind == "secret" || protectedSetting.containsMatchIn(k)
                val old = if (secret) "" else settings.str(k)
                val v = pending[k] ?: old
                fun edit(new: String) {
                    if (new == old) pending.remove(k) else pending[k] = new
                }
                Panel {
                    if (title != k) Text(k, fontSize = 12.sp, color = Muted)
                    if (kind == "toggle" || settings.opt(k) is Boolean)
                        Toggle(title, v.lowercase() in listOf("1", "on", "true")) {
                            edit(if (it) "1" else "0")
                        }
                    else
                        Field(
                            v,
                            title + if (secret) "（留空保留）" else "",
                            if (!secret && (kind == "paragraph" || v.length > 90)) 4 else 1,
                            secret,
                            ::edit,
                        )
                    if (settings.has(k))
                        Command(s, "重置此项", pending.isEmpty(), "恢复「$title」的默认值？") {
                            val body = json("keys" to JSONArray().put(k))
                            if (prefix.endsWith('.')) body.put("extensionId", prefix.dropLast(1))
                            s.api.fetch("api/settings", body = body, method = "DELETE")
                            reload()
                        }
                }
            }
        }
    }
}

@Composable
fun Permissions(s: Session, payload: J, reload: () -> Unit) {
    Loaded(
        s,
        "groups",
        { json("groups" to JSONArray(allRows("groups")), "tags" to JSONArray(allRows("tags"))) },
    ) { data, _ ->
        val groups = data.list("groups")
        val rules = payload.obj("permissions")
        var prefix by rememberSaveable { mutableStateOf("") }
        var q by rememberSaveable { mutableStateOf("") }
        val keys =
            (permissionNames.keys
                    .filter {
                        prefix.isBlank() ||
                            it.startsWith("discussion.") ||
                            it in listOf("viewForum", "startDiscussion")
                    }
                    .map { prefix + it } +
                    rules.keysList().filter {
                        if (prefix.isEmpty()) !it.matches(Regex("tag[0-9]+[.].+"))
                        else it.startsWith(prefix)
                    })
                .distinct()
                .filter {
                    it.contains(q, true) ||
                        permissionNames[it.removePrefix(prefix)].orEmpty().contains(q, true)
                }
        Column(Modifier.padding(horizontal = 12.dp)) {
            Row(
                Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                FilterChip(prefix.isEmpty(), { prefix = "" }, { Text("全站") })
                data
                    .list("tags")
                    .filter { it.a.yes("isRestricted") }
                    .forEach { tag ->
                        val key = "tag" + tag.id + "."
                        FilterChip(key == prefix, { prefix = key }, { Text(tag.a.str("name")) })
                    }
            }
            Field(q, "搜索权限") { q = it }
            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(keys, key = { it }) { k ->
                    val before = rules.ids(k)
                    var grant by remember(k) { mutableStateOf(before) }
                    Panel {
                        Text(
                            permissionNames[k.removePrefix(prefix)] ?: k,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(k, color = Muted, fontSize = 12.sp)
                        groups
                            .filter {
                                it.id != "1" &&
                                    (it.id != "2" ||
                                        it.id in before ||
                                        k.endsWith("viewForum") ||
                                        k == "searchUsers")
                            }
                            .forEach { g ->
                                Toggle(g.a.str("namePlural").ifBlank { g.id }, g.id in grant) {
                                    grant = if (it) grant + g.id else grant - g.id
                                }
                            }
                        Command(s, "保存权限", grant != before, "更改 $k 的授权？") {
                            require(s.api.admin().obj("permissions").ids(k) == before) {
                                "权限已变动，请刷新"
                            }
                            s.api.fetch(
                                "api/permission",
                                body =
                                    json("permission" to k, "groupIds" to JSONArray(grant.toList())),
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
fun Extensions(s: Session, payload: J, reload: () -> Unit) {
    val extensions = payload.obj("extensions")
    val settings = payload.obj("settings")
    val enabled =
        runCatching {
                if (settings.opt("extensions_enabled") is String)
                    json("ids" to JSONArray(settings.str("extensions_enabled"))).ids("ids")
                else settings.ids("extensions_enabled")
            }
            .getOrNull() ?: return Hint("无法读取扩展状态，请刷新", "刷新", reload)
    var q by rememberSaveable { mutableStateOf("") }
    Column(Modifier.padding(horizontal = 12.dp)) {
        Field(q, "查找扩展") { q = it }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            items(extensions.keysList().filter { it.contains(q, true) }, key = { it }) { id ->
                val active = id in enabled
                Panel {
                    Text(
                        extensions
                            .obj(id)
                            .obj("extra")
                            .obj("flarum-extension")
                            .str("title")
                            .ifBlank { id },
                        fontWeight = FontWeight.Bold,
                    )
                    Text(id, color = Muted)
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        TextButton({ s.go("config", "扩展设置", "$id.") }) { Text("设置") }
                        TextButton({ s.go("readme", "扩展说明", id) }) { Text("说明") }
                        Command(
                            s,
                            if (active) "停用" else "启用",
                            question = if (active) "停用 $id？" else "启用 $id？",
                        ) {
                            s.api.fetch(
                                "api/extensions/$id",
                                body = json("enabled" to !active),
                                method = "PATCH",
                            )
                            reload()
                        }
                        if (!active)
                            Command(s, "清除数据", question = "永久移除 $id 的所有数据？") {
                                s.api.fetch("api/extensions/$id", method = "DELETE")
                                reload()
                            }
                    }
                }
            }
        }
    }
}
