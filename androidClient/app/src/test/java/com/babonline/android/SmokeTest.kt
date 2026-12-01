package com.babonline.android

import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import com.babonline.android.ui.auth.passwordKeyboardOptions
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class SmokeTest {
    @Test
    fun smoke() {
        assertEquals(4, 2 + 2)
    }

    @Test
    fun m5PasswordKeyboardOptionsEnforcePasswordTypeAndDisableAutocorrect() {
        val opts = passwordKeyboardOptions(ImeAction.Go)
        assertEquals("M5: password fields must use KeyboardType.Password", KeyboardType.Password, opts.keyboardType)
        assertFalse("M5: password fields must disable autoCorrect", opts.autoCorrectEnabled ?: true)
        assertEquals(ImeAction.Go, opts.imeAction)
    }
}
