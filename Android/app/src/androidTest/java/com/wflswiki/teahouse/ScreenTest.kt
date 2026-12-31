package com.wflswiki.teahouse

import androidx.compose.ui.test.*
import org.junit.Test

class EmulatorTest : SharedScreens() {
    @Test
    fun hideKeyboardWithoutLosingDraft() {
        find("说书人").performClick()
        find("对话会保存并发送给第三方模型。今日剩余 42 tokens")
        ui.onNode(hasSetTextAction()).performClick().performTextInput("保留这条草稿")
        ui.waitUntil(8000) {
            ui.onAllNodesWithContentDescription("收起键盘").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithContentDescription("收起键盘").performClick()
        find("我的")
        find("保留这条草稿")
    }
}
