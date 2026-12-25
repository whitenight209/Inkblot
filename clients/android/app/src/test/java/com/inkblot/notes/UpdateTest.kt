package com.inkblot.notes

import org.junit.Assert.*
import org.junit.Test

class UpdateTest {
    private fun release(version: String) = """
        {"tag_name":"android-v$version","draft":false,"prerelease":false,
         "assets":[{"name":"Inkblot-$version-Android.apk","size":1234,"digest":"sha256:${"a".repeat(64)}"}]}
    """.trimIndent()

    @Test fun selectsHighestStableAndroidReleaseOnly() {
        val feed = """[{"tag_name":"v9.9.9"},${release("0.2.10")},${release("0.2.9")},
            ${release("1.0.0").replace("false", "true")}]"""
        assertEquals("0.2.10", androidUpdate(feed, "0.2.8")?.version)
        assertNull(androidUpdate(feed, "0.2.10"))
        assertNull(androidUpdate(feed, "0.3.0"))
    }

    @Test fun rejectsBadMetadata() {
        val valid = "[${release("1.0.0")}]"
        for (invalid in listOf(valid.replace("1234", "0"), valid.replace("sha256:", "wrong:"),
            valid.replace("Inkblot-", "Other-"))) {
            assertThrows(Exception::class.java) { androidUpdate(invalid, "0.2.2") }
        }
    }
}
