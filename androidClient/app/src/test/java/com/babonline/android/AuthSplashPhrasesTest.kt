package com.babonline.android

import com.babonline.android.ui.auth.SPLASH_PHRASES
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Keeps Android's sign-in one-liners identical (same words and order) to the web client's
 * `client/src/ui/screens/SignIn.js` `SPLASH_PHRASES`, matching iOS's `AuthSplashTests.testPhrasesMatchTheWeb`.
 */
class AuthSplashPhrasesTest {

    private fun repoRoot(): File {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").canonicalFile
        while (dir != null) {
            if (File(dir, "client/src/ui/screens/SignIn.js").exists()) return dir
            dir = dir.parentFile
        }
        error("Cannot locate repo root containing client/src/ui/screens/SignIn.js from ${System.getProperty("user.dir")}")
    }

    @Test
    fun splashPhrasesMatchWebSignInJsInExactOrder() {
        val jsFile = File(repoRoot(), "client/src/ui/screens/SignIn.js")
        val web = parseSplashPhrases(jsFile.readText())
        assertTrue("Expected at least 10 SPLASH_PHRASES in SignIn.js, got ${web.size}", web.size >= 10)
        assertEquals(
            "Update SPLASH_PHRASES in AuthScreens.kt to match client/src/ui/screens/SignIn.js",
            web,
            SPLASH_PHRASES,
        )
    }

    @Test
    fun phraseParserHandlesBothQuoteStylesEscapesAndComments() {
        val sample = """
            const x = 1;
            export const SPLASH_PHRASES = [
              'a!',
              "it's",
              'don\'t', // trailing comment with 'ignored'
            ];
            const other = ['no'];
        """.trimIndent()
        assertEquals(listOf("a!", "it's", "don't"), parseSplashPhrases(sample))
    }

    private fun parseSplashPhrases(source: String): List<String> {
        val marker = "SPLASH_PHRASES = ["
        val start = source.indexOf(marker)
        require(start >= 0) { "Missing `$marker` in SignIn.js" }
        val bodyStart = start + marker.length
        val end = source.indexOf("];", bodyStart)
        require(end >= 0) { "Missing closing `];` for SPLASH_PHRASES" }
        val body = source.substring(bodyStart, end)

        val out = mutableListOf<String>()
        val cur = StringBuilder()
        var quote: Char? = null
        var escaped = false
        var i = 0
        while (i < body.length) {
            val ch = body[i]
            if (quote != null) {
                when {
                    escaped -> { cur.append(ch); escaped = false }
                    ch == '\\' -> escaped = true
                    ch == quote -> {
                        out.add(cur.toString())
                        cur.setLength(0)
                        quote = null
                    }
                    else -> cur.append(ch)
                }
            } else if (ch == '/' && i + 1 < body.length && body[i + 1] == '/') {
                val nl = body.indexOf('\n', i + 2)
                if (nl < 0) break else i = nl
            } else if (ch == '\'' || ch == '"') {
                quote = ch
            }
            i++
        }
        return out
    }
}
