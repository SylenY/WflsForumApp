package com.wflswiki.teahouse

import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test

class CoreTest {
    private fun page(vararg ids: Int, next: Int? = null): Doc {
        val raw =
            json(
                "data" to
                    JSONArray(
                        ids.map {
                            ref("dialog-messages", it.toString())
                                .put("attributes", json("number" to it))
                        }
                    )
            )
        if (next != null)
            raw.put("links", json("next" to "/api/dialog-messages?page%5Boffset%5D=$next"))
        return Doc(raw)
    }

    @Test
    fun timelineRetainsHistoryAndDropsGaps() {
        val first = Timeline().merge(page(4, 3, next = 2), false)
        val older = first.merge(page(3, 2, 1), true)
        val fresh = older.merge(page(5, 4, next = 2), false)
        assertEquals(listOf("5", "4", "3", "2", "1"), fresh.rows.map { it.id })
        assertNull(fresh.next)
        val gap = fresh.merge(page(9, 8, next = 2), false)
        assertEquals(listOf("9", "8"), gap.rows.map { it.id })
        assertEquals("2", gap.next?.get("page[offset]"))
    }

    @Test
    fun newAndExistingDialog() {
        val first = messagePayload("", "7", "  你好 ").obj("data")
        assertEquals("7", first.a.list("users").single().id)
        assertEquals("你好", first.a.str("content"))
        val reply = messagePayload("3", "7", "再见").obj("data")
        assertEquals("3", reply.rel("dialog").obj("data").id)
        assertFalse(reply.a.has("users"))
    }

    @Test
    fun cachedFeedIsScopedAndExpires() {
        val store = FeedStore()
        val key = Filter("", "", "", false)
        store.save(key, page(2, 1), false, 10)
        assertTrue(store.fresh(key, 120009))
        assertFalse(store.fresh(key, 120010))
        assertNull(store[key.copy(board = "test")])
        store.reset()
        assertNull(store[key])
    }

    @Test
    fun markdownAndStreaming() {
        assertEquals("\$\$x+1\$\$", mathMarkdown("\\(x+1\\)"))
        assertEquals("\u0060\$x\$\u0060", mathMarkdown("\u0060\$x\$\u0060"))
        assertTrue(mathMarkdown("\\[a+b\\]").contains("\n\$\$\na+b\n\$\$\n"))
        assertEquals("茶", discard("茶🍵", 1))
    }

    @Test
    fun csrfAndStream() {
        MockWebServer().use { server ->
            server.start()
            val host = server.url("/").toString().trimEnd('/')
            val api = Api(forum = host, ai = host)
            server.enqueue(
                MockResponse()
                    .addHeader("X-CSRF-Token", "local")
                    .addHeader("Set-Cookie", "session=mock; Path=/")
                    .setBody("{}")
            )
            server.enqueue(MockResponse().setBody("{}"))
            server.enqueue(
                MockResponse()
                    .setHeader("Content-Type", "text/event-stream")
                    .setBody(
                        listOf("meta", "delta", "done").joinToString("") {
                            "data: " + json("type" to it) + "\n\n"
                        }
                    )
            )
            val events = mutableListOf<String>()
            runBlocking {
                api.patch("notifications", "1", json("isRead" to true))
                api.stream(json("message" to "test")) { events.add(it.str("type")) }
            }
            assertEquals("/api?include=actor", server.takeRequest().path)
            val req = server.takeRequest()
            assertEquals("local", req.getHeader("X-CSRF-Token"))
            assertEquals("session=mock", req.getHeader("Cookie"))
            assertEquals("1", server.takeRequest().getHeader("X-Wiki-AI"))
            assertEquals(listOf("meta", "delta", "done"), events)
        }
    }

    @Test
    fun loginRememberRestoreAndRedirectLogout() {
        MockWebServer().use { server ->
            val host = server.url("/").toString().trimEnd('/')
            val api = Api(forum = host, ai = host)
            val actor = """{"data":{"relationships":{"actor":{"data":{"id":"7"}}}}}"""
            fun csrf() = MockResponse().setHeader("X-CSRF-Token", "example").setBody("{}")
            server.enqueue(csrf())
            server.enqueue(
                MockResponse()
                    .setHeader("Set-Cookie", "flarum_remember=example; Path=/; Max-Age=3600")
                    .setBody("{}")
            )
            server.enqueue(MockResponse().setBody(actor))
            server.enqueue(csrf())
            server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "/"))
            runBlocking {
                api.login("student", "example-password")
                val restored = Api(api.remember()!!, forum = host, ai = host)
                val doc = Doc(restored.fetch("api"))
                assertEquals("7", doc.single(doc.data, "actor").id)
                restored.logout()
            }
            assertEquals("/api?include=actor", server.takeRequest().path)
            val login = server.takeRequest()
            assertEquals("/login", login.path)
            assertTrue(org.json.JSONObject(login.body.readUtf8()).getBoolean("remember"))
            assertEquals("flarum_remember=example", server.takeRequest().getHeader("Cookie"))
            server.takeRequest()
            assertEquals("/logout", server.takeRequest().path)
        }
    }

    @Test
    fun forumDownloadFollowsStorageRedirectAndRejectsSignInPage() {
        MockWebServer().use { server ->
            val host = server.url("/").toString().trimEnd('/')
            val api = Api(forum = host)
            fun redirect(to: String) = MockResponse().setResponseCode(302).setHeader("Location", to)
            val req = okhttp3.Request.Builder().url("$host/api/fof/download/123").build()
            server.enqueue(redirect("/assets/files/example.txt"))
            server.enqueue(MockResponse().setHeader("Content-Type", "text/plain").setBody("test"))
            server.enqueue(redirect("/login"))
            server.enqueue(redirect("http://example.invalid/test"))
            server.enqueue(
                MockResponse()
                    .setHeader("Content-Type", "text/html")
                    .setBody("<html>Sign in</html>")
            )
            val out = java.io.ByteArrayOutputStream()
            runBlocking {
                api.copyForumFile(req) { out }
                repeat(3) {
                    val error = runCatching {
                        api.copyForumFile(req) {
                            fail("must not write")
                            out
                        }
                    }
                    assertTrue(error.exceptionOrNull() is IllegalArgumentException)
                }
            }
            assertEquals("test", out.toString())
            assertEquals("/api/fof/download/123", server.takeRequest().path)
            assertEquals("/assets/files/example.txt", server.takeRequest().path)
        }
    }

    @Test
    fun interruptedStoryPreservesBothDraftsAndAttachments() {
        MockWebServer().use { server ->
            val host = server.url("/").toString().trimEnd('/')
            server.enqueue(MockResponse().setResponseCode(401).setBody("{}"))
            val chat =
                StoryState().apply {
                    draft = "first"
                    files = listOf(json("id" to 1))
                    ready = true
                }
            runBlocking {
                val failure = kotlinx.coroutines.CompletableDeferred<String>()
                chat.send(this, Api(forum = host, ai = host)) { failure.complete(it) }
                chat.draft = "second"
                assertTrue(kotlinx.coroutines.withTimeout(5000) { failure.await() }.isNotBlank())
            }
            assertEquals("first\nsecond", chat.draft)
            assertEquals("1", chat.files.single().id)
            assertTrue(chat.messages.isEmpty())
            assertFalse(chat.ready)
            assertFalse(chat.sending)
        }
    }

    @Test
    fun stoppingStoryBeforeAnAnswerRestoresTheDraft() {
        MockWebServer().use { server ->
            val host = server.url("/").toString().trimEnd('/')
            server.enqueue(
                MockResponse().setSocketPolicy(okhttp3.mockwebserver.SocketPolicy.NO_RESPONSE)
            )
            val chat =
                StoryState().apply {
                    ready = true
                    draft = "先留着"
                }
            runBlocking {
                chat.send(this, Api(forum = host, ai = host)) { fail(it) }
                kotlinx.coroutines.yield()
                chat.stop()
            }
            assertEquals("先留着", chat.draft)
            assertTrue(chat.messages.isEmpty())
            assertFalse(chat.sending)
        }
    }

    @Test
    fun upstreamErrorDiscardsUncommittedTextAndKeepsTheQuestion() {
        MockWebServer().use { server ->
            val host = server.url("/").toString().trimEnd('/')
            val stream =
                listOf(
                        json("type" to "delta", "text" to "🍵茶"),
                        json("type" to "error", "error" to "请重试", "discard_chars" to 2),
                    )
                    .joinToString("") { "data: $it\n\n" }
            server.enqueue(
                MockResponse().setHeader("Content-Type", "text/event-stream").setBody(stream)
            )
            val chat =
                StoryState().apply {
                    ready = true
                    draft = "出一道题"
                }
            runBlocking {
                val failure = kotlinx.coroutines.CompletableDeferred<String>()
                chat.send(this, Api(forum = host, ai = host)) { failure.complete(it) }
                assertEquals("请重试", kotlinx.coroutines.withTimeout(5000) { failure.await() })
            }
            assertTrue(chat.messages.isEmpty())
            assertEquals("出一道题", chat.draft)
        }
    }
}
