package cn.afterword.afterword

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import org.junit.Rule
import org.junit.Test

@org.junit.runner.RunWith(org.robolectric.RobolectricTestRunner::class)
@org.robolectric.annotation.Config(sdk = [34], qualifiers = "w320dp-h640dp")
class NarrowScreenTest {
    @get:Rule val ui = createAndroidComposeRule<MainActivity>()

    // 独立沙箱模拟窄屏，避免修改真实设备数据。
    @Test
    fun completeReadingAndReturn(): Unit =
        with(ui) {
            onNodeWithText("安排一件事").performClick()
            onNodeWithText("想做什么").performTextInput("读书")
            onNodeWithText("书名").performTextInput("测试书")
            onNodeWithText("放进我的计划").performScrollTo().performClick()
            waitUntil(5000) { onAllNodesWithText("继续阅读").fetchSemanticsNodes().isNotEmpty() }
            onNodeWithText("继续阅读").performClick()
            onNodeWithText("读到第几页").performScrollTo().performTextInput("38")
            onNodeWithText("保存这次记录").performScrollTo().performClick()
            waitUntil(5000) {
                onAllNodesWithText("已完成与跳过", substring = true).fetchSemanticsNodes().isNotEmpty()
            }
            onNodeWithText("记录").performClick()
            onNodeWithText("读到第 38 页", substring = true).assertExists()
            onNodeWithText("今日").performClick()
            onNodeWithText("已完成与跳过", substring = true).performClick()
            onNodeWithText("读书").assertExists()
        }
}
