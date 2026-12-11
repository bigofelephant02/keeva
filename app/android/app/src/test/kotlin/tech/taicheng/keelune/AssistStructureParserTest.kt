package tech.taicheng.keelune

import android.text.InputType
import android.view.View
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AssistStructureParserTest {
    private data class FakeAssistNode(
        override val autofillId: String? = null,
        override val autofillType: Int = View.AUTOFILL_TYPE_NONE,
        override val autofillHints: List<String> = emptyList(),
        override val htmlTag: String? = null,
        override val htmlAttributes: List<Pair<String?, String?>> = emptyList(),
        override val inputType: Int = 0,
        override val webDomain: String? = null,
        override val webScheme: String? = null,
        override val isFocused: Boolean = false,
        override val children: List<AssistNodeSource<String>> = emptyList(),
    ) : AssistNodeSource<String>

    @Test
    fun delegatesRawNodesAndMapsReturnedNodeIndicesToOsIds() {
        val nodes = listOf(
            AutofillNodeSnapshot.fromSdkFacts(
                id = "root",
                webDomain = "login.example.com",
                webScheme = "https",
            ),
            AutofillNodeSnapshot.fromSdkFacts(
                id = "user-id",
                autofillType = View.AUTOFILL_TYPE_TEXT,
                htmlTag = "input",
                htmlInputType = "email",
                htmlAutocomplete = "username",
                isFocused = false,
            ),
            AutofillNodeSnapshot.fromSdkFacts(
                id = "pass-id",
                autofillType = View.AUTOFILL_TYPE_TEXT,
                htmlTag = "input",
                htmlInputType = "password",
                htmlAutocomplete = "current-password",
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD,
                isFocused = true,
            ),
            AutofillNodeSnapshot.fromSdkFacts(
                id = "otp-id",
                autofillType = View.AUTOFILL_TYPE_TEXT,
                autofillHints = listOf("2faAppOTPCode"),
                inputType = InputType.TYPE_CLASS_NUMBER,
            ),
        )
        var capturedPackage: String? = null
        var capturedRawNodes: List<RawAssistNode>? = null
        val parsed = AssistStructureParser.parseNodes("com.android.chrome", nodes) { pkg, raw ->
            capturedPackage = pkg
            capturedRawNodes = raw
            SystemClassifyAssistResponse.Classified(
                appId = "com.android.chrome",
                webDomain = "login.example.com",
                webScheme = "https",
                usernameNode = 1,
                passwordNode = 2,
                otpNode = 3,
                fieldSet = SystemFillFieldSet.USERNAME_PASSWORD,
            )
        }!!

        val rawNodes = requireNotNull(capturedRawNodes)
        assertEquals("com.android.chrome", capturedPackage)
        assertEquals(4, rawNodes.size)
        assertFalse(rawNodes[0].fieldHint.focusableInput)
        assertEquals("email", rawNodes[1].fieldHint.htmlInputType)
        assertEquals("username", rawNodes[1].htmlAutocomplete)
        assertTrue(rawNodes[1].fieldHint.focusableInput)
        assertTrue(rawNodes[2].fieldHint.isPassword)
        assertTrue(rawNodes[2].isFocused)
        assertTrue(rawNodes[3].fieldHint.isNumeric)
        assertEquals(listOf("2faAppOTPCode"), rawNodes[3].fieldHint.autofillHints)

        assertEquals("com.android.chrome", parsed.appId)
        assertEquals("login.example.com", parsed.webDomain)
        assertEquals("https", parsed.webScheme)
        assertEquals("user-id", parsed.usernameId)
        assertEquals("pass-id", parsed.passwordId)
        assertEquals("otp-id", parsed.otpId)
        assertEquals(SystemFillFieldSet.USERNAME_PASSWORD, parsed.fieldSet)
    }

    @Test
    fun collectNodesEmitsAllOriginAndInputFactsWithoutOriginSeenOrSelfExclusion() {
        val tree = FakeAssistNode(
            autofillId = null,
            webDomain = "first.example.invalid",
            webScheme = "https",
            children = listOf(
                FakeAssistNode(
                    autofillId = null,
                    webDomain = "second.example.invalid",
                    webScheme = "http",
                    inputType = InputType.TYPE_CLASS_TEXT,
                ),
                FakeAssistNode(
                    autofillId = "pass-1",
                    autofillType = View.AUTOFILL_TYPE_TEXT,
                    htmlTag = "input",
                    htmlAttributes = listOf("type" to "password", "autocomplete" to "current-password"),
                    inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
                    isFocused = true,
                ),
                FakeAssistNode(
                    autofillId = "notes-1",
                    autofillType = View.AUTOFILL_TYPE_TEXT,
                    inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE,
                ),
            ),
        )
        val collected = mutableListOf<AutofillNodeSnapshot<String>>()
        AssistStructureParser.collectNodes(tree, collected)

        assertEquals(4, collected.size)
        assertEquals("first.example.invalid", collected[0].webDomain)
        assertFalse(collected[0].fieldHint.focusableInput)
        // Must NOT drop second origin node via OriginSeen state in Kotlin.
        assertEquals("second.example.invalid", collected[1].webDomain)
        assertEquals("http", collected[1].webScheme)
        assertFalse(collected[1].fieldHint.focusableInput)

        assertTrue(collected[2].fieldHint.focusableInput)
        assertTrue(collected[2].fieldHint.isPassword)
        assertEquals("password", collected[2].fieldHint.htmlInputType)
        assertEquals("current-password", collected[2].htmlAutocomplete)

        assertTrue(collected[3].fieldHint.focusableInput)
        assertTrue(collected[3].fieldHint.isMultiline)
    }

    @Test
    fun extractFieldHintMapsAndroidSdkInputTypesAccurately() {
        val numericPin = AssistStructureParser.extractFieldHint(
            hasAutofillId = true,
            autofillType = View.AUTOFILL_TYPE_TEXT,
            inputType = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD,
        )
        assertTrue(numericPin.isNumeric)
        assertTrue(numericPin.isPassword)
        assertFalse(numericPin.isEmail)
        assertFalse(numericPin.isMultiline)
        assertTrue(numericPin.focusableInput)

        val webEmail = AssistStructureParser.extractFieldHint(
            hasAutofillId = true,
            autofillType = View.AUTOFILL_TYPE_TEXT,
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS,
        )
        assertTrue(webEmail.isEmail)
        assertFalse(webEmail.isPassword)
        assertTrue(webEmail.focusableInput)

        val visiblePassword = AssistStructureParser.extractFieldHint(
            hasAutofillId = true,
            autofillType = View.AUTOFILL_TYPE_TEXT,
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
        )
        assertTrue(visiblePassword.isPassword)
        assertTrue(visiblePassword.focusableInput)
    }

    @Test
    fun returnsNullWhenRustClassifierReturnsNoneOrInvalidOrOutOfRangeIndex() {
        val nodes = listOf(
            AutofillNodeSnapshot.fromSdkFacts(
                id = "pw",
                autofillType = View.AUTOFILL_TYPE_TEXT,
                autofillHints = listOf("password"),
            ),
        )
        assertNull(
            AssistStructureParser.parseNodes("tech.taicheng.keelune", nodes) { _, _ ->
                SystemClassifyAssistResponse.None
            },
        )
        assertNull(
            AssistStructureParser.parseNodes("com.example.app", nodes) { _, _ ->
                SystemClassifyAssistResponse.InvalidRequest
            },
        )
        assertNull(
            AssistStructureParser.parseNodes("com.example.app", nodes) { _, _ ->
                SystemClassifyAssistResponse.Classified(
                    appId = "com.example.app",
                    webDomain = null,
                    webScheme = null,
                    usernameNode = null,
                    passwordNode = 5,
                    otpNode = null,
                    fieldSet = SystemFillFieldSet.PASSWORD,
                )
            },
        )
    }
}
