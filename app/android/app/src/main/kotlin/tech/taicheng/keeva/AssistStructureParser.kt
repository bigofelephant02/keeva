package tech.taicheng.keeva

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
            htmlName: String? = null,
            htmlId: String? = null,
            htmlLabel: String? = null,
            uaAutofillHints: String? = null,
            viewHint: String? = null,
            viewIdEntry: String? = null,
            visibility: Int = View.VISIBLE,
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
                htmlName = htmlName,
                htmlId = htmlId,
                htmlLabel = htmlLabel,
                uaAutofillHints = uaAutofillHints,
                viewHint = viewHint,
                viewIdEntry = viewIdEntry,
                visibility = visibility,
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
    val visibility: Int get() = View.VISIBLE
    val hint: String? get() = null
    val idEntry: String? get() = null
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
    override val visibility: Int get() = node.visibility
    override val hint: String? get() = node.hint
    override val idEntry: String? get() = node.idEntry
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
        htmlName: String? = null,
        htmlId: String? = null,
        htmlLabel: String? = null,
        uaAutofillHints: String? = null,
        viewHint: String? = null,
        viewIdEntry: String? = null,
        visibility: Int = View.VISIBLE,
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
        val isHidden = visibility != View.VISIBLE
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
            isHidden = isHidden,
            focusableInput = focusableInput,
            autofillHints = autofillHints,
            htmlInputType = htmlInputType,
            viewHint = viewHint?.takeIf { it.isNotBlank() },
            viewIdEntry = viewIdEntry?.takeIf { it.isNotBlank() },
            htmlName = htmlName?.takeIf { it.isNotBlank() },
            htmlId = htmlId?.takeIf { it.isNotBlank() },
            htmlLabel = htmlLabel?.takeIf { it.isNotBlank() },
            uaAutofillHints = uaAutofillHints?.takeIf { it.isNotBlank() },
        )
    }

    /** Extracts raw Android SDK node facts in traversal order without origin dedup or business rules. */
    internal fun <ID : Any> collectNodes(
        node: AssistNodeSource<ID>,
        out: MutableList<AutofillNodeSnapshot<ID>>,
        inheritedDomain: String? = null,
        inheritedScheme: String? = null,
    ) {
        var htmlInputType: String? = null
        var htmlAutocomplete: String? = null
        var htmlName: String? = null
        var htmlId: String? = null
        var uaAutofillHints: String? = null
        val labelParts = mutableListOf<String>()
        for ((key, value) in node.htmlAttributes) {
            val trimmed = value?.trim()?.takeIf { it.isNotEmpty() } ?: continue
            when (key?.lowercase()) {
                "type" -> htmlInputType = trimmed
                "autocomplete" -> htmlAutocomplete = trimmed
                "name" -> htmlName = trimmed
                "id" -> htmlId = trimmed
                "ua-autofill-hints" -> uaAutofillHints = trimmed
                "label", "placeholder", "aria-label" -> labelParts += trimmed
            }
        }
        val htmlLabel = labelParts.takeIf { it.isNotEmpty() }?.joinToString(" ")
        val fieldHint = extractFieldHint(
            hasAutofillId = node.autofillId != null,
            autofillType = node.autofillType,
            autofillHints = node.autofillHints,
            htmlTag = node.htmlTag,
            htmlInputType = htmlInputType,
            htmlName = htmlName,
            htmlId = htmlId,
            htmlLabel = htmlLabel,
            uaAutofillHints = uaAutofillHints,
            viewHint = node.hint,
            viewIdEntry = node.idEntry,
            visibility = node.visibility,
            inputType = node.inputType,
        )
        val ownDomain = node.webDomain?.takeIf { it.isNotBlank() }
        val ownScheme = node.webScheme?.takeIf { it.isNotBlank() }
        val nextDomain = ownDomain ?: inheritedDomain
        val nextScheme = ownScheme ?: inheritedScheme
        val hasOriginFact = node.webDomain != null || node.webScheme != null
        if (fieldHint.focusableInput || hasOriginFact) {
            out += AutofillNodeSnapshot(
                id = node.autofillId,
                fieldHint = fieldHint,
                htmlTag = node.htmlTag,
                htmlAutocomplete = htmlAutocomplete,
                webDomain = node.webDomain ?: if (node.isFocused) nextDomain else null,
                webScheme = node.webScheme ?: if (node.isFocused) nextScheme else null,
                isFocused = node.isFocused,
            )
        }
        for (child in node.children) {
            collectNodes(child, out, nextDomain, nextScheme)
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
