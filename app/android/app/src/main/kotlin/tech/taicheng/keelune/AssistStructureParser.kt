package tech.taicheng.keelune

import android.app.assist.AssistStructure
import android.text.InputType
import android.view.View
import android.view.autofill.AutofillId

internal data class AutofillNodeSnapshot<ID : Any>(
    val id: ID?,
    val fieldHint: SystemFieldHint = SystemFieldHint(),
    val htmlTag: String? = null,
    val htmlAutocomplete: String? = null,
    val webDomain: String? = null,
    val webScheme: String? = null,
    val isFocused: Boolean = false,
) {
    fun toRawNode(): RawAssistNode = RawAssistNode(
        fieldHint = fieldHint,
        htmlTag = htmlTag,
        htmlAutocomplete = htmlAutocomplete,
        webDomain = webDomain,
        webScheme = webScheme,
        isFocused = isFocused,
    )

    companion object {
        fun <ID : Any> fromSdkFacts(
            id: ID?,
            autofillType: Int = View.AUTOFILL_TYPE_NONE,
            autofillHints: List<String> = emptyList(),
            htmlTag: String? = null,
            htmlInputType: String? = null,
            htmlAutocomplete: String? = null,
            webDomain: String? = null,
            webScheme: String? = null,
            inputType: Int = 0,
            isFocused: Boolean = false,
        ): AutofillNodeSnapshot<ID> = AutofillNodeSnapshot(
            id = id,
            fieldHint = AssistStructureParser.extractFieldHint(
                hasAutofillId = id != null,
                autofillType = autofillType,
                autofillHints = autofillHints,
                htmlTag = htmlTag,
                htmlInputType = htmlInputType,
                inputType = inputType,
            ),
            htmlTag = htmlTag,
            htmlAutocomplete = htmlAutocomplete,
            webDomain = webDomain,
            webScheme = webScheme,
            isFocused = isFocused,
        )
    }
}

internal data class ParsedAutofillForm<ID : Any>(
    val appId: String,
    val webDomain: String?,
    val webScheme: String?,
    val usernameId: ID?,
    val passwordId: ID?,
    val otpId: ID?,
    val fieldSet: SystemFillFieldSet,
)

internal interface AssistNodeSource<ID : Any> {
    val autofillId: ID?
    val autofillType: Int
    val autofillHints: List<String>
    val htmlTag: String?
    val htmlAttributes: List<Pair<String?, String?>>
    val inputType: Int
    val webDomain: String?
    val webScheme: String?
    val isFocused: Boolean
    val children: List<AssistNodeSource<ID>>
}

private class ViewNodeAdapter(
    private val node: AssistStructure.ViewNode,
) : AssistNodeSource<AutofillId> {
    override val autofillId: AutofillId? get() = node.autofillId
    override val autofillType: Int get() = node.autofillType
    override val autofillHints: List<String>
        get() = node.autofillHints?.filterNotNull().orEmpty()
    override val htmlTag: String? get() = node.htmlInfo?.tag
    override val htmlAttributes: List<Pair<String?, String?>>
        get() = node.htmlInfo?.attributes?.map { it.first to it.second }.orEmpty()
    override val inputType: Int get() = node.inputType
    override val webDomain: String? get() = node.webDomain
    override val webScheme: String? get() = node.webScheme
    override val isFocused: Boolean get() = node.isFocused
    override val children: List<AssistNodeSource<AutofillId>>
        get() = buildList(node.childCount) {
            for (i in 0 until node.childCount) {
                node.getChildAt(i)?.let { add(ViewNodeAdapter(it)) }
            }
        }
}

internal object AssistStructureParser {
    fun parse(
        structure: AssistStructure,
        classifier: (String, List<RawAssistNode>) -> SystemClassifyAssistResponse =
            SystemAutofillNative::classifyAssist,
    ): ParsedAutofillForm<AutofillId>? {
        val packageName = structure.activityComponent?.packageName ?: return null
        val nodes = buildList {
            for (i in 0 until structure.windowNodeCount) {
                val window = structure.getWindowNodeAt(i)
                val root = window.rootViewNode ?: continue
                collectNodes(ViewNodeAdapter(root), this)
            }
        }
        return parseNodes(packageName, nodes, classifier)
    }

    internal fun extractFieldHint(
        hasAutofillId: Boolean,
        autofillType: Int = View.AUTOFILL_TYPE_NONE,
        autofillHints: List<String> = emptyList(),
        htmlTag: String? = null,
        htmlInputType: String? = null,
        inputType: Int = 0,
    ): SystemFieldHint {
        val inputClass = inputType and InputType.TYPE_MASK_CLASS
        val variation = inputType and InputType.TYPE_MASK_VARIATION
        val isTextClass = inputClass == InputType.TYPE_CLASS_TEXT
        val isNumberClass = inputClass == InputType.TYPE_CLASS_NUMBER
        val isPassword = (isTextClass && (
            variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
            )) || (isNumberClass && variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD)
        val isEmail = isTextClass && (
            variation == InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS ||
                variation == InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS
            )
        val isNumeric = isNumberClass
        val isMultiline = isTextClass && (inputType and InputType.TYPE_TEXT_FLAG_MULTI_LINE) != 0
        val focusableInput = hasAutofillId && (
            autofillType != View.AUTOFILL_TYPE_NONE ||
                autofillHints.isNotEmpty() ||
                htmlTag != null ||
                inputType != 0
            )
        return SystemFieldHint(
            isPassword = isPassword,
            isEmail = isEmail,
            isNumeric = isNumeric,
            isMultiline = isMultiline,
            focusableInput = focusableInput,
            autofillHints = autofillHints,
            htmlInputType = htmlInputType,
        )
    }

    /** Extracts raw Android SDK node facts in traversal order without origin dedup or business rules. */
    internal fun <ID : Any> collectNodes(
        node: AssistNodeSource<ID>,
        out: MutableList<AutofillNodeSnapshot<ID>>,
    ) {
        var htmlInputType: String? = null
        var htmlAutocomplete: String? = null
        for ((key, value) in node.htmlAttributes) {
            when (key?.lowercase()) {
                "type" -> htmlInputType = value
                "autocomplete" -> htmlAutocomplete = value
            }
        }
        val fieldHint = extractFieldHint(
            hasAutofillId = node.autofillId != null,
            autofillType = node.autofillType,
            autofillHints = node.autofillHints,
            htmlTag = node.htmlTag,
            htmlInputType = htmlInputType,
            inputType = node.inputType,
        )
        val hasOriginFact = node.webDomain != null || node.webScheme != null
        if (fieldHint.focusableInput || hasOriginFact) {
            out += AutofillNodeSnapshot(
                id = node.autofillId,
                fieldHint = fieldHint,
                htmlTag = node.htmlTag,
                htmlAutocomplete = htmlAutocomplete,
                webDomain = node.webDomain,
                webScheme = node.webScheme,
                isFocused = node.isFocused,
            )
        }
        for (child in node.children) {
            collectNodes(child, out)
        }
    }

    internal fun <ID : Any> parseNodes(
        packageName: String,
        nodes: List<AutofillNodeSnapshot<ID>>,
        classifier: (String, List<RawAssistNode>) -> SystemClassifyAssistResponse =
            SystemAutofillNative::classifyAssist,
    ): ParsedAutofillForm<ID>? {
        if (packageName.isBlank()) return null
        val rawNodes = nodes.map(AutofillNodeSnapshot<ID>::toRawNode)
        val classified = classifier(packageName, rawNodes) as? SystemClassifyAssistResponse.Classified
            ?: return null

        fun resolveId(index: Int?): ID? {
            if (index == null || index !in nodes.indices) return null
            return nodes[index].id
        }

        val usernameId = if (classified.usernameNode != null) {
            resolveId(classified.usernameNode) ?: return null
        } else {
            null
        }
        val passwordId = if (classified.passwordNode != null) {
            resolveId(classified.passwordNode) ?: return null
        } else {
            null
        }
        val otpId = if (classified.otpNode != null) {
            resolveId(classified.otpNode) ?: return null
        } else {
            null
        }

        return ParsedAutofillForm(
            appId = classified.appId,
            webDomain = classified.webDomain,
            webScheme = classified.webScheme,
            usernameId = usernameId,
            passwordId = passwordId,
            otpId = otpId,
            fieldSet = classified.fieldSet,
        )
    }
}
