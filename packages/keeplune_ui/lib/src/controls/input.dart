part of '../product_controls.dart';

/// Keeps search scheduling alive across responsive changes to the input layout.
class KSearchDebounce {
  static const delay = Duration(milliseconds: 250);

  Timer? _timer;

  void schedule(VoidCallback submit) {
    cancel();
    _timer = Timer(delay, () {
      _timer = null;
      submit();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

class KTextInput extends TextField {
  const KTextInput({super.key, super.groupId, super.controller, super.focusNode, super.undoController, super.decoration, super.textInputAction, super.textCapitalization, super.style, super.strutStyle, super.textAlign, super.textAlignVertical, super.textDirection, super.readOnly, super.toolbarOptions, super.showCursor, super.autofocus, super.statesController, super.obscuringCharacter, super.obscureText, super.autocorrect, super.enableSuggestions, super.maxLines, super.minLines, super.expands, super.maxLength, super.maxLengthEnforcement, super.onChanged, super.onEditingComplete, super.onSubmitted, super.onAppPrivateCommand, super.inputFormatters, super.enabled, super.ignorePointers, super.cursorWidth, super.cursorHeight, super.cursorRadius, super.cursorOpacityAnimates, super.cursorColor, super.cursorErrorColor, super.selectionHeightStyle, super.selectionWidthStyle, super.keyboardAppearance, super.scrollPadding, super.dragStartBehavior, super.selectAllOnFocus, super.selectionControls, super.onTap, super.onTapAlwaysCalled, super.onTapOutside, super.onTapUpOutside, super.mouseCursor, super.buildCounter, super.scrollController, super.scrollPhysics, super.autofillHints, super.contentInsertionConfiguration, super.clipBehavior, super.restorationId, super.scribbleEnabled, super.stylusHandwritingEnabled, super.enableIMEPersonalizedLearning, super.enableInlinePrediction, super.contextMenuBuilder, super.canRequestFocus, super.spellCheckConfiguration, super.magnifierConfiguration, super.hintLocales, super.keyboardType, super.smartDashesType, super.smartQuotesType, super.enableInteractiveSelection});
  @override State<TextField> createState() => _KTextInputState();
}
class _KTextInputState extends State<TextField> {
  @override Widget build(BuildContext context) => _surface(context, TextField(
    groupId: widget.groupId,
    controller: widget.controller,
    focusNode: widget.focusNode,
    undoController: widget.undoController,
    decoration: widget.decoration,
    textInputAction: widget.textInputAction,
    textCapitalization: widget.textCapitalization,
    style: widget.style ?? _design(context).typography.body,
    strutStyle: widget.strutStyle,
    textAlign: widget.textAlign,
    textAlignVertical: widget.textAlignVertical,
    textDirection: widget.textDirection,
    readOnly: widget.readOnly,
    toolbarOptions: widget.toolbarOptions,
    showCursor: widget.showCursor,
    autofocus: widget.autofocus,
    statesController: widget.statesController,
    obscuringCharacter: widget.obscuringCharacter,
    obscureText: widget.obscureText,
    autocorrect: widget.autocorrect,
    enableSuggestions: widget.enableSuggestions,
    maxLines: widget.maxLines,
    minLines: widget.minLines,
    expands: widget.expands,
    maxLength: widget.maxLength,
    maxLengthEnforcement: widget.maxLengthEnforcement,
    onChanged: widget.onChanged,
    onEditingComplete: widget.onEditingComplete,
    onSubmitted: widget.onSubmitted,
    onAppPrivateCommand: widget.onAppPrivateCommand,
    inputFormatters: widget.inputFormatters,
    enabled: widget.enabled,
    ignorePointers: widget.ignorePointers,
    cursorWidth: widget.cursorWidth,
    cursorHeight: widget.cursorHeight,
    cursorRadius: widget.cursorRadius,
    cursorOpacityAnimates: widget.cursorOpacityAnimates,
    cursorColor: widget.cursorColor,
    cursorErrorColor: widget.cursorErrorColor,
    selectionHeightStyle: widget.selectionHeightStyle,
    selectionWidthStyle: widget.selectionWidthStyle,
    keyboardAppearance: widget.keyboardAppearance,
    scrollPadding: widget.scrollPadding,
    dragStartBehavior: widget.dragStartBehavior,
    selectAllOnFocus: widget.selectAllOnFocus,
    selectionControls: widget.selectionControls,
    onTap: widget.onTap,
    onTapAlwaysCalled: widget.onTapAlwaysCalled,
    onTapOutside: widget.onTapOutside,
    onTapUpOutside: widget.onTapUpOutside,
    mouseCursor: widget.mouseCursor,
    buildCounter: widget.buildCounter,
    scrollController: widget.scrollController,
    scrollPhysics: widget.scrollPhysics,
    autofillHints: widget.autofillHints,
    contentInsertionConfiguration: widget.contentInsertionConfiguration,
    clipBehavior: widget.clipBehavior,
    restorationId: widget.restorationId,
    scribbleEnabled: widget.scribbleEnabled,
    stylusHandwritingEnabled: widget.stylusHandwritingEnabled,
    enableIMEPersonalizedLearning: widget.enableIMEPersonalizedLearning,
    enableInlinePrediction: widget.enableInlinePrediction,
    contextMenuBuilder: widget.contextMenuBuilder,
    canRequestFocus: widget.canRequestFocus,
    spellCheckConfiguration: widget.spellCheckConfiguration,
    magnifierConfiguration: widget.magnifierConfiguration,
    hintLocales: widget.hintLocales,
    keyboardType: widget.keyboardType,
    smartDashesType: widget.smartDashesType,
    smartQuotesType: widget.smartQuotesType,
    enableInteractiveSelection: widget.enableInteractiveSelection,
  ));
}

