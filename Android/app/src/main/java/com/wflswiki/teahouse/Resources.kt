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
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject as J

val resourceNames =
    mapOf(
        "groups" to "用户组",
        "tags" to "标签",
        "badge-categories" to "徽章分类",
        "badges" to "徽章",
        "ranks" to "积分等级",
    )
private val robots =
    mapOf(
        "robotsNoindex" to "禁止索引",
        "robotsNofollow" to "禁止跟踪链接",
        "robotsNoarchive" to "禁止缓存",
        "robotsNoimageindex" to "禁止图片索引",
        "robotsNosnippet" to "禁止摘要",
    )

private fun J.display() = a.str("name").ifBlank { a.str("nameSingular") }.ifBlank { id }

private fun J.parent() = if (a.yes("isPrimary")) rel("parent").obj("data").id else "-"

private fun List<J>.structure(type: String) = map {
    listOf(
        it.id,
        it.parent(),
        it.a.str(if (type == "tags"||type=="groups") "position" else "order"),
        it.a.str("categoryId"),
    )
}

@Composable
fun Catalog(s: Session, type: String) {
    val tags = type == "tags"
    val badges = type == "badges"
    val params = if (tags) mapOf("include" to "parent") else emptyMap()
    Loaded(s, type, { json("data" to JSONArray(allRows(type, params))) }) { j, refresh ->
        val original = remember { j.list("data") }
        val rows = remember {
            original
                .sortedBy { it.a.optInt(if (tags||type=="groups") "position" else "order", Int.MAX_VALUE) }
                .toMutableStateList()
        }
        val levels = remember {
            original
                .associate {
                    it.id to if (tags) it.parent() else if (badges) it.a.str("categoryId") else ""
                }
                .toList()
                .toMutableStateMap()
        }
        var dirty by remember { mutableStateOf(false) }
        Column {
            Row(Modifier.horizontalScroll(rememberScrollState())) {
                TextButton(
                    { s.go("resource", "新建" + resourceNames[type], type) },
                    enabled = !dirty,
                ) {
                    Text("新建" + resourceNames[type])
                }
                if (dirty) {
                    TextButton(refresh) { Text("撤销") }
                    Command(s, "保存排序") {
                        require(
                            s.api.allRows(type, params).structure(type) == original.structure(type)
                        ) {
                            "其他人已更改顺序，请刷新"
                        }
                        val order =
                            when (type) {
                                "tags" ->
                                    rows
                                        .filter { levels[it.id] == "" }
                                        .map { tag ->
                                            json(
                                                "id" to tag.id,
                                                "children" to
                                                    JSONArray(
                                                        rows
                                                            .filter { levels[it.id] == tag.id }
                                                            .map { it.id }
                                                    ),
                                            )
                                        }
                                "groups" -> rows.map { it.id }
                                else ->
                                    rows
                                        .groupBy { levels[it.id] }
                                        .values
                                        .flatMap { items ->
                                            items.mapIndexed { i, r ->
                                                json("id" to r.id, "order" to i)
                                            }
                                        }
                            }
                        s.api.fetch("api/$type/order", body = json("order" to JSONArray(order)))
                        if (tags) s.restore(s.api)
                        refresh()
                    }
                } else Tool(Icons.Default.Refresh, "刷新", refresh)
            }
            val ordered =
                if (tags)
                    rows
                        .filter { levels[it.id] == "" }
                        .flatMap { parent ->
                            listOf(parent) + rows.filter { levels[it.id] == parent.id }
                        } + rows.filter { levels[it.id] == "-" }
                else rows.groupBy { levels[it.id] }.values.flatten()
            LazyColumn(
                contentPadding = PaddingValues(12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(ordered, key = { it.id }) { item ->
                    val level = levels[item.id]
                    val peers = rows.filter { levels[it.id] == level }
                    val pos = peers.indexOf(item)
                    Panel {
                        Text(
                            "#" +
                                item.id +
                                when {
                                    tags ->
                                        when (level) {
                                            "" -> " 主标签"
                                            "-" -> " 次标签"
                                            else -> " 子标签 · #$level"
                                        }
                                    badges -> " 分类 $level"
                                    else -> ""
                                },
                            color = Muted,
                        )
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            TextButton(
                                {
                                    s.go(
                                        "resource",
                                        "编辑" + resourceNames[type],
                                        type,
                                        Record(item, Doc(j)),
                                    )
                                },
                                Modifier.weight(1f),
                                enabled =
                                    !dirty,
                            ) {
                                Text(item.display())
                            }
                            if (type != "ranks" && level != "-")
                                for (offset in listOf(-1, 1)) peers.getOrNull(pos + offset)?.let {
                                    other ->
                                    Tool(
                                        if (offset < 0) Icons.Default.ArrowUpward
                                        else Icons.Default.ArrowDownward,
                                        if (offset < 0) "上移" else "下移",
                                    ) {
                                        java.util.Collections.swap(
                                            rows,
                                            rows.indexOf(item),
                                            rows.indexOf(other),
                                        )
                                        dirty = true
                                    }
                                }
                            if (tags && !levels.containsValue(item.id))
                                More(
                                    buildMap<String, () -> Unit> {
                                        put("设为主标签") {
                                            levels[item.id] = ""
                                            dirty = true
                                        }
                                        put("设为次标签") {
                                            levels[item.id] = "-"
                                            dirty = true
                                        }
                                        rows
                                            .filter { it != item && levels[it.id] == "" }
                                            .forEach { parent ->
                                                put("移到 " + parent.display() + " 下") {
                                                    levels[item.id] = parent.id
                                                    dirty = true
                                                }
                                            }
                                    }
                                )
                        }
                        if (badges) MenuItem(s, "查看获得者", "holders", item.id)
                        if (tags && s.permissions.yes("canConfigureSeo"))
                            MenuItem(s, "编辑页面元数据", "seo", "tags-" + item.id)
                    }
                }
            }
        }
    }
}

@Composable
fun ResourceForm(s: Session, type: String, item: J) {
    val a = item.a
    val id = item.id
    val seo = type == "seo_meta"
    val isNew = id.isBlank()
    val fields =
        when (type) {
            "groups" -> "nameSingular namePlural icon color isHidden"
            "tags" -> "name slug description color icon defaultSort isHidden isRestricted"
            "badge-categories" -> "name slug description isEnabled"
            "badges" ->
                "name slug description icon iconColor backgroundColor categoryId isActive isVisible notify rewardGroup triggerConfig"
            "ranks" -> "name points color"
            else ->
                "autoUpdateData title description keywords estimatedReadingTime " +
                    robots.keys.joinToString(" ") +
                    " twitterTitle twitterDescription twitterImageSource twitterImage openGraphTitle openGraphDescription openGraphImageSource openGraphImage"
        }.split(' ')
    val values = remember {
        fields
            .associateWith { k ->
                when (k) {
                    "notify" ->
                        (!a.obj("actions").has("send_notification") ||
                                a.obj("actions").yes("send_notification"))
                            .toString()
                    "rewardGroup" -> a.obj("actions").str("add_to_group")
                    "isVisible",
                    "isEnabled",
                    "isActive" -> if (isNew) "true" else a.str(k)
                    "categoryId" -> a.str(k).ifBlank { item.rel("category").obj("data").id }
                    else -> a.str(k)
                }
            }
            .toList()
            .toMutableStateMap()
    }
    val toggles =
        fields.filter {
            it.startsWith("is") || it in robots || it == "autoUpdateData" || it == "notify"
        }
    val labels = names + robots + mapOf("notify" to "发送通知", "rewardGroup" to "加入用户组编号（选填）")
    Form {
        Panel {
            fields.forEach { k ->
                val v = values[k].orEmpty()
                val label = labels[k] ?: k
                if (k in toggles)
                    Toggle(label, v == "true" || v == "1", !(type=="groups"&&id=="1"&&k=="isHidden")) { values[k] = it.toString() }
                else {
                    if (k == "triggerConfig") {
                        Text("留空为手动授予。自动规则支持多条件、标签和日期范围。", color = Muted)
                        if (v.isEmpty())
                            TextButton({
                                values[k] =
                                    json(
                                            "logic" to "AND",
                                            "conditions" to
                                                JSONArray()
                                                    .put(
                                                        json(
                                                            "metric" to "post_count",
                                                            "operator" to ">=",
                                                            "value" to 1,
                                                        )
                                                    ),
                                        )
                                        .toString(2)
                            }) {
                                Text("添加自动授予规则")
                            }
                    }
                    if (k.endsWith("ImageSource"))
                        Text("图片来源可选 auto、custom、fof-upload", color = Muted)
                    Field(
                        v,
                        label,
                        when (k) {
                            "triggerConfig" -> 5
                            "description" -> 3
                            else -> 1
                        },
                    ) {
                        values[k] = it
                    }
                }
            }
            Command(s, "保存修改", seo || (values[fields.first()].orEmpty().isNotBlank() && (type!="groups"||!values["namePlural"].isNullOrBlank()))) {
                val data = J()
                values.forEach { (k, v) ->
                    when (k) {
                        "notify",
                        "rewardGroup" -> Unit
                        "points",
                        "estimatedReadingTime",
                        "categoryId" ->
                            data.put(
                                k,
                                if (v.isBlank() && k != "points") J.NULL
                                else v.toIntOrNull() ?: error("请输入整数"),
                            )
                        "triggerConfig" ->
                            data.put(
                                k,
                                if (v.isBlank()) J.NULL
                                else
                                    J(v).also {
                                        require(it.list("conditions").isNotEmpty()) { "请添加授予条件" }
                                    },
                            )
                        in toggles -> data.put(k, v == "true" || v == "1")
                        else -> data.put(k, v.trim())
                    }
                }
                if(type=="groups"){
                    if(id=="1")data.remove("isHidden")
                    for(key in listOf("icon","color"))if(data.str(key).isBlank())data.put(key,J.NULL)
                }
                if (type == "badges") {
                    val actions =
                        J(a.obj("actions").toString())
                            .put("send_notification", values["notify"].toBoolean())
                    val group = values["rewardGroup"].orEmpty()
                    if (group.isBlank()) actions.remove("add_to_group")
                    else actions.put("add_to_group", group.toInt())
                    data.put("actions", actions)
                }
                when {
                    seo -> {
                        require(!isNew)
                        val body = row("seoMeta", data)
                        body.obj("data").put("id", id)
                        s.api.fetch("api/seo_meta/$id", body = body, method = "PATCH")
                    }
                    isNew -> s.api.fetch("api/$type", body = row(type, data))
                    else -> s.api.patch(type, id, data)
                }
                if (type == "tags") s.restore(s.api)
                s.back()
            }
            if (!seo && !isNew && !(type == "groups" && id in listOf("1", "2", "3")))
                Command(s, "永久删除" + item.display()) {
                    s.api.fetch("api/$type/$id", method = "DELETE")
                    if (type == "tags") s.restore(s.api)
                    s.back()
                }
        }
    }
}
