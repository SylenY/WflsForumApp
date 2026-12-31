package com.wflswiki.teahouse

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import java.util.concurrent.atomic.AtomicInteger
import okhttp3.mockwebserver.*
import org.junit.*

abstract class SharedScreens {
    @get:Rule val ui = createComposeRule()
    private val server = MockWebServer()
    private val feeds = AtomicInteger()
    @Volatile private var sent = false
    private lateinit var session: Session
    @Volatile private var role = "student"
    @Volatile private var saved = ""

    private fun actor(): String {
        if (role == "guest") return """{"data":{"attributes":{}}}"""
        val user =
            json(
                "type" to "users",
                "id" to "1",
                "attributes" to
                    json(
                        "username" to "甲",
                        "wflsVerified" to (role != "member"),
                        "isAdmin" to (role == "admin"),
                    ),
            )
        val attrs =
            json(
                "canRevealAnonymousAuthors" to (role == "moderator"),
                "canStartPolls" to true,
                "canViewFlags" to (role == "moderator"),
                "canModerateVerification" to (role == "moderator"),
            )
        return json(
                "data" to
                    json(
                        "attributes" to attrs,
                        "relationships" to json("actor" to one("users", "1")),
                    ),
                "included" to org.json.JSONArray().put(user),
            )
            .toString()
    }

    @get:Rule val testName = org.junit.rules.TestName()

    private fun asRole(name: String) {
        Assert.assertEquals(name, role)
        find("我的").performClick()
    }

    private fun select(label: String) {
        ui.onNodeWithText(label).performScrollTo().performClick()
    }

    @Before
    fun launch() {
        role =
            when (testName.methodName) {
                "guest" -> "guest"
                "unverified" -> "member"
                "adminGroup",
                "books",
                "settings" -> "admin"
                "flags",
                "staffPrivacy" -> "moderator"
                else -> "student"
            }
        server.dispatcher =
            object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val result = MockResponse().addHeader("X-CSRF-Token", "local")
                    val body =
                        when (request.requestUrl!!.encodedPath) {
                            "/api" -> actor()
                            "/admin" ->
                                """<script type="application/json" id="flarum-json-payload">{"payload":{"settings":{"forum_title":"测试站"},"permissions":{"viewForum":["2"]},"extensions":{}}}</script>"""
                            "/api/polls",
                            "/api/groups/1" -> {
                                if (
                                    request.method ==
                                        (if (request.path == "/api/polls") "POST" else "PATCH")
                                ) {
                                    saved = request.body.readUtf8()
                                }
                                "{}"
                            }
                            "/api/settings" -> {
                                saved = request.body.readUtf8()
                                "{}"
                            }
                            "/api/flags" ->
                                if (request.method == "GET")
                                    """{"data":[{"id":"2","attributes":{"reason":"测试举报"},"relationships":{"post":{"data":{"type":"posts","id":"3"}}}}]}"""
                                else "{}"
                            "/api/posts/3/flags" -> {
                                saved = request.method.orEmpty()
                                "{}"
                            }
                            "/api/admin/textbooks" ->
                                """{"textbooks":[{"id":8,"filename":"测试教材.pdf","status":"ready"}]}"""
                            "/api/admin/textbooks/8/rebuild" -> {
                                saved = request.method.orEmpty()
                                "{}"
                            }
                            "/api/tags" ->
                                """{"data":[{"type":"tags","id":"13","attributes":{"slug":"anonymous","name":"匿名版","isPrimary":true,"canStartDiscussion":true}}]}"""
                            "/api/discussions/11" ->
                                """{"data":{"id":"11","attributes":{"title":"发帖校验"}}}"""
                            "/api/discussions" ->
                                if (request.method == "POST") {
                                    saved = request.body.readUtf8()
                                    """{"data":{"id":"11"}}"""
                                } else {
                                    feeds.incrementAndGet()
                                    """{"data":[{"id":"11","attributes":{"title":"茶馆测试讨论"}}]}"""
                                }
                            "/api/dialogs" ->
                                """{"data":[{"id":"8","attributes":{"title":"乙同学","canSendMessage":true,"unreadCount":1}}]}"""
                            "/api/dialogs/8" ->
                                """{"data":{"attributes":{"canSendMessage":true}}}"""
                            "/api/dialog-messages" ->
                                if (request.method == "POST") {
                                    sent = true
                                    """{"data":{"relationships":{"dialog":{"data":{"id":"8"}}}}}"""
                                } else if (sent)
                                    """{"data":[{"id":"6","attributes":{"number":6,"contentHtml":"<p>收到啦</p>"},"relationships":{"user":{"data":{"id":"1"}}}}]}"""
                                else
                                    """{"data":[{"id":"5","attributes":{"number":5,"contentHtml":"<p>上午好</p>"}}]}"""
                            "/api/notifications" ->
                                """{"data":[{"id":"3","attributes":{"contentType":"postLiked"}}]}"""
                            "/api/me" ->
                                json(
                                        "logged_in" to true,
                                        "is_admin" to (role == "admin"),
                                        "quota" to json("remaining" to 42),
                                    )
                                    .toString()
                            "/api/chat" ->
                                listOf(
                                        json("type" to "meta", "conversation_id" to 7),
                                        json("type" to "delta", "text" to "答案 \\(x+1\\)"),
                                        json("type" to "done"),
                                    )
                                    .joinToString("") { "data: $it\n\n" }
                            "/api/users/1" ->
                                if (request.method == "PATCH") {
                                    saved = request.body.readUtf8()
                                    "{}"
                                } else """{"data":{"id":"1","attributes":{"wflsVerified":true}}}"""
                            else -> """{"data":[]}"""
                        }
                    if (request.requestUrl!!.encodedPath == "/api/chat")
                        result.setHeader("Content-Type", "text/event-stream")
                    return result.setBody(body)
                }
            }
        server.start()
        val host = server.url("/").toString().trimEnd('/')
        ui.runOnIdle {
            session =
                Session(
                    androidx.test.core.app.ApplicationProvider.getApplicationContext<
                        android.app.Application
                    >(),
                    Api(forum = host, ai = host),
                )
        }
        ui.setContent { House(session) }
        find("茶馆测试讨论")
    }

    @After
    fun close() {
        server.shutdown()
    }

    protected fun find(label: String): SemanticsNodeInteraction {
        try {
            ui.waitUntil(10000) { ui.onAllNodesWithText(label).fetchSemanticsNodes().isNotEmpty() }
        } catch (e: ComposeTimeoutException) {
            throw AssertionError("未找到 $label " + ui.onRoot().printToString(), e)
        }
        return ui.onNodeWithText(label).assertIsDisplayed()
    }

    @Test
    fun messagesAndCache() {
        find("消息").performClick()
        find("乙同学").performClick()
        find("上午好")
        ui.onNode(hasSetTextAction()).performTextInput("收到啦")
        ui.onNodeWithContentDescription("发送").assertIsEnabled().performClick()
        val bubble = hasText("收到啦") and !hasSetTextAction()
        ui.waitUntil(8000) { ui.onAllNodes(bubble).fetchSemanticsNodes().isNotEmpty() }
        ui.onNode(bubble).assertIsDisplayed()
        Assert.assertTrue(sent)
        ui.onNodeWithContentDescription("返回").performClick()
        find("通知").performClick()
        find("茶友 · 赞了你的帖子")
        find("茶馆").performClick()
        find("茶馆测试讨论")
        Assert.assertEquals(1, feeds.get())
    }

    @Test
    fun storyAndVerification() {
        find("说书人").performClick()
        find("对话会保存并发送给第三方模型。今日剩余 42 tokens")
        ui.onNode(hasSetTextAction()).performTextInput("你好")
        ui.onNodeWithContentDescription("发送").assertIsEnabled().performClick()
        find("复制原文")
        ui.runOnIdle { Assert.assertEquals("7", session.chat.id) }
        find("我的").performClick()
        ui.onNodeWithText("学生认证").performScrollTo().performClick()
        find("入学年份")
        ui.onNodeWithText("2015", substring = true).assertDoesNotExist()
    }

    @Test
    fun mathIsTypeset() {
        val renderer =
            storyRenderer(
                androidx.test.core.app.ApplicationProvider.getApplicationContext<
                    android.app.Application
                >(),
                42f,
                android.graphics.Color.BLACK,
            ) {}
        val span = renderer.toMarkdown(mathMarkdown("行内 \\(a+b\\)\n\n\\[\\frac{1}{2}\\]"))
        val classes = span.getSpans(0, span.length, Any::class.java).map { it.javaClass.simpleName }
        Assert.assertTrue(classes.toString(), "JLatexInlineAsyncDrawableSpan" in classes)
        Assert.assertTrue(classes.toString(), "JLatexAsyncDrawableSpan" in classes)
    }

    @Test
    fun guest() {
        asRole("guest")
        find("登录或注册")
        ui.onNodeWithText("茶馆管理").assertDoesNotExist()
        find("消息").performClick()
        find("登录茶馆后即可使用")
    }

    @Test
    fun unverified() {
        asRole("member")
        ui.onNodeWithText("茶馆管理").assertDoesNotExist()
        find("说书人").performClick()
        find("完成学生认证后即可使用说书人")
    }

    @Test
    fun flags() {
        asRole("moderator")
        ui.onNodeWithText("茶馆管理").assertDoesNotExist()
        select("举报队列")
        find("清除此帖的举报").performClick()
        find("确认").performClick()
        ui.waitUntil(8000) {
            ui.waitForIdle()
            saved == "DELETE"
        }
    }

    @Test
    fun settings() {
        asRole("admin")
        select("茶馆管理")
        select("站点与扩展设置")
        find("测试站").performTextReplacement("新名称")
        find("保存修改（1）").performClick()
        find("确认").performClick()
        ui.waitUntil(8000) {
            ui.waitForIdle()
            saved.isNotEmpty()
        }
        Assert.assertEquals("新名称", org.json.JSONObject(saved).getString("forum_title"))
    }

    @Test
    fun books() {
        asRole("admin")
        select("说书人管理")
        find("课本知识库").performClick()
        find("重建索引").performScrollTo().performClick()
        find("确认").performClick()
        ui.waitUntil(8000) {
            ui.waitForIdle()
            saved == "POST"
        }
    }

    private fun fill(label: String, text: String) {
        ui.onNode(hasText(label) and hasSetTextAction()).performScrollTo().performTextInput(text)
    }

    @Test
    fun addPollToPost() {
        ui.runOnIdle { session.go("postPoll", "为帖子添加投票", "123") }
        find("问题")
        fill("问题", "选哪种茶？")
        fill("选项 1", "绿茶")
        fill("选项 2", "红茶")
        select("发布投票")
        find("确认").performClick()
        ui.waitUntil(8000) {
            ui.waitForIdle()
            saved.isNotBlank()
        }
        val data = org.json.JSONObject(saved).obj("data")
        Assert.assertEquals("123", data.rel("post").obj("data").id)
        Assert.assertEquals(2, data.a.list("options").size)
    }

    @Test
    fun adminGroup() {
        asRole("admin")
        val attrs = json("nameSingular" to "管理员", "namePlural" to "管理员们", "isHidden" to false)
        val group = Record(json("id" to "1", "attributes" to attrs), Doc(json()))
        ui.runOnIdle { session.go("resource", "编辑用户组", "groups", group) }
        find("保存修改")
        ui.onNode(isToggleable()).assertIsNotEnabled()
        select("保存修改")
        find("确认").performClick()
        ui.waitUntil(8000) {
            ui.waitForIdle()
            saved.isNotBlank()
        }
        val data = org.json.JSONObject(saved).obj("data").a
        Assert.assertEquals("管理员", data.str("nameSingular"))
        Assert.assertFalse(data.has("isHidden"))
        Assert.assertTrue(data.isNull("color"))
    }

    @Test
    fun publishWithPoll() {
        ui.onNodeWithContentDescription("发帖").performClick()
        select("匿名版")
        find("普通读者只能看到匿名身份，管理人员可以查看真实身份。")
        fill("标题", "发帖校验")
        fill("正文", "保留正文")
        ui.waitForIdle()
        if (ui.onAllNodesWithContentDescription("收起键盘").fetchSemanticsNodes().isNotEmpty())
            ui.onNodeWithContentDescription("收起键盘").performClick()
        ui.waitForIdle()
        select("提及")
        find("板块").performClick()
        find("#anonymous").performClick()
        select("添加投票")
        fill("问题", "周末活动")
        fill("选项 1", "读书")
        fill("选项 2", "运动")
        select("添加到讨论")
        find("确认").performClick()
        ui.onNodeWithText("周末活动").assertExists()
        ui.onNodeWithText("发布讨论").performScrollTo().assertIsEnabled().performClick()
        ui.waitUntil(8000) {
            ui.waitForIdle()
            saved.isNotBlank()
        }
        val data = org.json.JSONObject(saved).obj("data")
        Assert.assertTrue(data.a.str("content").contains("#anonymous"))
        Assert.assertTrue(data.a.str("content").contains("保留正文"))
        Assert.assertEquals(2, data.a.obj("poll").list("options").size)
        Assert.assertEquals("13", data.rel("tags").list("data").single().id)
    }

    @Test
    fun staffPrivacy() {
        asRole("moderator")
        select("个人资料与偏好")
        find("匿名板块显示真实作者")
        ui.onNode(isToggleable()).performClick()
        select("保存修改")
        ui.waitUntil(8000) {
            ui.waitForIdle()
            saved.isNotBlank()
        }
        Assert.assertTrue(
            org.json
                .JSONObject(saved)
                .obj("data")
                .a
                .obj("preferences")
                .yes("wflsRevealAnonymousAuthors")
        )
        ui.runOnIdle { Assert.assertNull(session.feed[Filter("", "", "", false)]) }
    }

    @Test
    fun studentPrivacy() {
        find("我的").performClick()
        select("个人资料与偏好")
        find("浏览偏好")
        ui.onNodeWithText("匿名板块显示真实作者").assertDoesNotExist()
    }
}
