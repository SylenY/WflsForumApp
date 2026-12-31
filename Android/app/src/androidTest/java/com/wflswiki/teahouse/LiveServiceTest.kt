package com.wflswiki.teahouse

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import java.io.File
import kotlinx.coroutines.*
import org.json.JSONObject as J
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Opt-in production smoke test. The private fixture file must contain disposable accounts only. */
class LiveServiceTest {
    private suspend fun actor(api: Api): Pair<J, J> {
        val doc = Doc(api.fetch("api", mapOf("include" to "actor")))
        return doc.single(doc.data, "actor") to doc.data.a
    }

    @Test
    fun disposableAccounts() = runBlocking {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val fixture = File(app.filesDir, "android-live-fixture.json")
        assumeTrue("No disposable account fixture", fixture.isFile)
        val accounts = J(fixture.readText()).list("accounts")
        assertEquals(5, accounts.size)
        val clients = mutableMapOf<String, Api>()
        val ids = mutableMapOf<String, String>()
        try {
            assertTrue(actor(Api()).first.id.isBlank())
            assertTrue(Api().fetch("api/discussions", mapOf("page[limit]" to "1")).has("data"))
            for (account in accounts) {
                val role = account.str("role")
                val name = account.str("username")
                require(name.matches(Regex("muse-test-[a-z0-9]+")))
                val api = Api()
                clients[role] = api
                api.login(name, account.str("password"))
                val (user, permissions) = actor(api)
                assertEquals(role, name, user.a.str("username"))
                ids[role] = user.id
                assertEquals(role, role == "admin", user.a.yes("isAdmin"))
                assertEquals(
                    role,
                    role in listOf("student", "peer", "moderator"),
                    user.a.yes("wflsVerified"),
                )
                assertEquals(
                    role,
                    role in listOf("moderator", "admin"),
                    permissions.yes("canModerateVerification"),
                )
                assertEquals(
                    role,
                    role in listOf("moderator", "admin"),
                    permissions.yes("canViewFlags"),
                )
                val remember = api.remember() ?: error("Missing remember cookie for $role")
                val store = Remember(app, "instrumentation-session")
                try {
                    store.save(remember)
                    val renewed = Api(store.load() ?: error("Keystore restore failed"))
                    assertEquals(role, user.id, actor(renewed).first.id)
                } finally {
                    store.clear()
                }
                if (role == "member") {
                    assertTrue(runCatching { api.connect() }.isFailure)
                    assertFalse(api.fetch("api/me", story = true).yes("logged_in"))
                } else {
                    val me = api.connect()
                    assertEquals(role, name, me.str("username"))
                    assertEquals(role, role == "admin", me.yes("is_admin"))
                    if (role == "admin") {
                        assertTrue(api.admin().has("permissions"))
                        assertTrue(api.fetch("api/admin/textbooks", story = true).has("textbooks"))
                    }
                }
                println("LIVE PASS: $role login, stored session, and role checks")
            }
            val student = clients.getValue("student")
            val peer = clients.getValue("peer")
            val events = InboxEvents()
            val listener = launch {
                events.listen(peer, actor(peer).second, ids.getValue("peer"), "", "", false)
            }
            try {
                withTimeout(25000) { while (!events.connected) delay(100) }
                val before = events.messages
                val content = "武外茶馆 Android 临时私信测试"
                val sent =
                    Doc(
                        student.fetch(
                            "api/dialog-messages",
                            body = messagePayload("", ids.getValue("peer"), content),
                        )
                    )
                val dialog = sent.data.rel("dialog").obj("data").id
                assertTrue(dialog.isNotBlank())
                // The fallback refresh timer must not be counted as a WebSocket message.
                withTimeout(7000) {
                    while (events.messages == before || !events.newMessages) delay(80)
                }
                val feed = Doc(peer.fetch("api/dialog-messages", mapOf("filter[dialog]" to dialog)))
                assertTrue(feed.rows.any { plain(it.a.str("contentHtml")) == content })
                peer.patch("dialogs", dialog, json("lastReadMessageId" to sent.data.id.toLong()))
                println(
                    "LIVE PASS: two-account private message, WebSocket delivery, history, and read state"
                )
            } finally {
                listener.cancelAndJoin()
            }
            val attachment =
                student
                    .fetch(
                        "api/upload",
                        body = json("filename" to "android-test.txt", "data_base64" to "dGVzdA=="),
                        story = true,
                    )
                    .obj("attachment")
            assertEquals(
                "test",
                student.download(attachment.id).bufferedReader().use { it.readText() },
            )
            var conversation = ""
            var answered = false
            try {
                student.stream(
                    json(
                        "message" to "请只回复：收到。",
                        "attachment_ids" to org.json.JSONArray().put(attachment.id.toLong()),
                    )
                ) { event ->
                    when (event.str("type")) {
                        "meta" -> conversation = event.str("conversation_id")
                        "delta" -> answered = answered || event.str("text").isNotBlank()
                    }
                }
                assertTrue(answered)
                assertTrue(conversation.isNotBlank())
                val path = "api/conversations/$conversation"
                assertTrue(student.fetch(path, story = true).list("messages").size >= 2)
                assertEquals(
                    404,
                    (runCatching { peer.fetch(path, story = true) }.exceptionOrNull() as? ApiError)
                        ?.status,
                )
                student.fetch(
                    path,
                    body = json("title" to "Android 临时测试"),
                    method = "PATCH",
                    story = true,
                )
                assertEquals(
                    "Android 临时测试",
                    student.fetch(path, story = true).obj("conversation").str("title"),
                )
                println(
                    "LIVE PASS: assistant upload, download, streaming, history, rename, and conversation isolation"
                )
            } finally {
                if (conversation.isNotBlank())
                    student.fetch(
                        "api/conversations/$conversation",
                        method = "DELETE",
                        story = true,
                    )
                else
                    runCatching {
                        student.fetch(
                            "api/attachments/" + attachment.id,
                            method = "DELETE",
                            story = true,
                        )
                    }
            }
            for (api in clients.values) {
                api.logout()
                assertTrue(actor(api).first.id.isBlank())
                assertFalse(api.fetch("api/me", story = true).yes("logged_in"))
            }
        } finally {
            clients.values.forEach { runCatching { it.logout() } }
        }
    }
}
