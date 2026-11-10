package dev.keeplune.keeplune

import android.content.Context
import android.graphics.Color
import android.os.Build
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.text.method.PasswordTransformationMethod
import android.util.TypedValue
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class SecureInputFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, id: Int, args: Any?): PlatformView =
        SecureInput(context, MethodChannel(messenger, "dev.keeplune/android-secure-input/$id"), args as? String)
}

private class SecureInput(
    context: Context,
    private val channel: MethodChannel,
    label: String?,
) : PlatformView {
    private val editor = EditText(context)
    private val keyboard = context.getSystemService(InputMethodManager::class.java)
    private var command = 0L
    private var replacing = false
    private var retired = false

    init {
        editor.apply {
            setSingleLine(true)
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            transformationMethod = PasswordTransformationMethod.getInstance()
            setBackgroundColor(Color.TRANSPARENT)
            setPadding(0, 0, 0, 0)
            includeFontPadding = false
            contentDescription = label
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
            if (Build.VERSION.SDK_INT >= 29) importantForContentCapture =
                View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS
            setTextIsSelectable(false)
            isLongClickable = false
            imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or
                EditorInfo.IME_FLAG_NO_EXTRACT_UI
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    if (!replacing && !retired) send("edit")
                }
            })
            onFocusChangeListener = View.OnFocusChangeListener { _, focused ->
                if (!retired) channel.invokeMethod("focus", focused)
            }
            setOnEditorActionListener { _, action, _ ->
                if (action != EditorInfo.IME_ACTION_DONE && action != EditorInfo.IME_ACTION_NEXT) false
                else {
                    if (!retired) send("submit")
                    true
                }
            }
        }
        channel.setMethodCallHandler { call, result ->
            if (retired) {
                result.success(null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "replace" -> {
                    val text = call.argument<String>("text")
                    val version = call.argument<Number>("command")?.toLong()
                    if (text == null || version == null || version < command) {
                        result.error("invalid", null, null)
                        return@setMethodCallHandler
                    }
                    command = version
                    if (editor.text.toString() != text) {
                        replacing = true
                        try {
                            editor.setText(text)
                            editor.setSelection(editor.length())
                        } finally {
                            replacing = false
                        }
                    }
                }
                "settings" -> {
                    val enabled = call.argument<Boolean>("enabled") == true &&
                        call.argument<Boolean>("readOnly") != true
                    editor.isEnabled = enabled
                    call.argument<Number>("color")?.let { editor.setTextColor(it.toInt()) }
                    call.argument<Number>("size")?.let {
                        editor.setTextSize(TypedValue.COMPLEX_UNIT_DIP, it.toFloat())
                    }
                    val action = if (call.argument<Boolean>("done") == true)
                        EditorInfo.IME_ACTION_DONE else EditorInfo.IME_ACTION_NEXT
                    editor.imeOptions = action or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or
                        EditorInfo.IME_FLAG_NO_EXTRACT_UI
                }
                "focus" -> if (call.arguments == true && editor.isEnabled) {
                    editor.requestFocus()
                    editor.post {
                        if (!retired && editor.hasFocus()) {
                            keyboard?.showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT)
                        }
                    }
                } else {
                    if (editor.hasFocus()) keyboard?.hideSoftInputFromWindow(editor.windowToken, 0)
                    editor.clearFocus()
                }
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            result.success(null)
        }
    }

    private fun send(event: String) {
        channel.invokeMethod(event, mapOf("text" to editor.text.toString(), "command" to command))
    }

    private fun retire() {
        if (retired) return
        retired = true
        if (editor.hasFocus()) keyboard?.hideSoftInputFromWindow(editor.windowToken, 0)
        editor.clearFocus()
        editor.text.clear()
        channel.setMethodCallHandler(null)
    }

    override fun getView(): View = editor
    override fun dispose() = retire()
}
