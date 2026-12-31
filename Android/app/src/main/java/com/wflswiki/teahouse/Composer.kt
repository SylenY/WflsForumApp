package com.wflswiki.teahouse

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.*

fun TextFieldValue.wrap(prefix: String, suffix: String = "", sample: String = ""): TextFieldValue {
    val start = selection.min
    val end = selection.max
    val chosen = text.substring(start, end).ifBlank { sample }
    val v = prefix + chosen + suffix
    val range =
        if (start == end && sample.isNotEmpty())
            TextRange(start + prefix.length, start + prefix.length + chosen.length)
        else TextRange(start + v.length)
    return TextFieldValue(text.replaceRange(start, end, v), range)
}

@Composable
fun EditorSheet(title: String, close: () -> Unit, body: @Composable () -> Unit) {
    Dialog(
        close,
        DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.safeDrawingPadding().imePadding()) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Tool(Icons.Default.Close, "关闭", close)
                    Text(title, style = MaterialTheme.typography.titleMedium)
                }
                Box(Modifier.weight(1f)) { body() }
            }
        }
    }
}

@Composable
fun MentionPicker(s: Session, choose: (String) -> Unit) {
    var kind by remember { mutableStateOf("users") }
    var search by remember { mutableStateOf("") }
    Loaded(s, s.user.id, { fetch("api/users/" + s.user.id).obj("data").a }) { data, _ ->
        Column(Modifier.padding(horizontal = 12.dp)) {
            Row {
                mapOf("users" to "茶友", "groups" to "用户组", "tags" to "板块").forEach { (k, label) ->
                    if (k != "groups" || data.yes("canMentionGroups"))
                        FilterChip(k == kind, { kind = k }, { Text(label) })
                }
            }
            if (kind == "users") Field(search, "查找茶友") { search = it }
            Pages(
                s,
                kind,
                if (kind == "users" && search.isNotBlank()) mapOf("filter[q]" to search.trim())
                else emptyMap(),
            ) { r ->
                val label =
                    when (kind) {
                        "users" -> r.item.name
                        "groups" -> r.a.str("nameSingular")
                        else -> r.a.str("name")
                    }
                val token =
                    if (kind == "tags") "#" + r.a.str("slug")
                    else
                        "@\"" +
                            label.replace("\"", "") +
                            "\"#" +
                            (if (kind == "groups") "g" else "") +
                            r.id
                Panel(Modifier.clickable { choose("$token ") }) {
                    Text(label)
                    Text(token, color = Muted)
                }
            }
        }
    }
}

@Composable
fun Formatting(edit: (String, String, String) -> Unit) {
    val options =
        listOf(
            listOf("粗体", "**", "**", "粗体"),
            listOf("斜体", "*", "*", "斜体"),
            listOf("删除线", "~~", "~~", "删除线"),
            listOf("链接", "[", "](https://)", "链接"),
            listOf("图片", "![", "](https://)", "图片说明"),
            listOf("小标题", "\n## ", "", "标题"),
            listOf("引用", "\n> ", "", "引用"),
            listOf("无序列表", "\n- ", "", "条目"),
            listOf("有序列表", "\n1. ", "", "条目"),
            listOf("代码", "~~~\n", "\n~~~\n", "代码"),
        )
    options.forEach { (label, left, right, sample) ->
        TextButton({ edit(left, right, sample) }) { Text(label) }
    }
}

@Composable
fun Download(s: Session, uuid: String, label: String, post: String = "") {
    val ctx = LocalContext.current
    val save =
        rememberLauncherForActivityResult(
            ActivityResultContracts.CreateDocument("application/octet-stream")
        ) { dest ->
            if (dest != null)
                s.act {
                    s.api.saveFile(ctx, dest, uuid, post)
                    s.notice = "附件已保存"
                }
        }
    TextButton({ save.launch(label.substringAfterLast('/').ifBlank { "附件" }) }, enabled = !s.busy) {
        Icon(Icons.Default.Download, null)
        Text("下载 " + label, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
fun Photo(s: Session, url: String) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    val transform = rememberTransformableState { zoom, pan, _ ->
        scale = (scale * zoom).coerceIn(1f, 6f)
        offset = if (scale == 1f) Offset.Zero else offset + pan
    }
    Column {
        Box(
            Modifier.fillMaxWidth()
                .weight(1f)
                .clip(androidx.compose.ui.graphics.RectangleShape)
                .transformable(transform)
        ) {
            coil.compose.AsyncImage(
                url,
                "图片",
                Modifier.fillMaxSize().graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                    translationX = offset.x
                    translationY = offset.y
                },
                onError = { s.notice = "图片加载失败" },
            )
        }
        val clip = LocalClipboardManager.current
        Row {
            TextButton({
                offset = Offset.Zero
                scale = 1f
            }) {
                Text("恢复大小")
            }
            TextButton({
                clip.setText(androidx.compose.ui.text.AnnotatedString(url))
                s.notice = "已复制"
            }) {
                Text("复制图片链接")
            }
        }
    }
}
