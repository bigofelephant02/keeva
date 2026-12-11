// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'close.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$CloseCoordinationStepView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseCoordinationStepView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CloseCoordinationStepView()';
}


}

/// @nodoc
class $CloseCoordinationStepViewCopyWith<$Res>  {
$CloseCoordinationStepViewCopyWith(CloseCoordinationStepView _, $Res Function(CloseCoordinationStepView) __);
}


/// Adds pattern-matching-related methods to [CloseCoordinationStepView].
extension CloseCoordinationStepViewPatterns on CloseCoordinationStepView {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( CloseCoordinationStepView_PromptWindow value)?  promptWindow,TResult Function( CloseCoordinationStepView_HideAndPromptNext value)?  hideAndPromptNext,TResult Function( CloseCoordinationStepView_CommitTerminate value)?  commitTerminate,TResult Function( CloseCoordinationStepView_AbortTerminate value)?  abortTerminate,TResult Function( CloseCoordinationStepView_StartQueuedTermination value)?  startQueuedTermination,TResult Function( CloseCoordinationStepView_NoOp value)?  noOp,required TResult orElse(),}){
final _that = this;
switch (_that) {
case CloseCoordinationStepView_PromptWindow() when promptWindow != null:
return promptWindow(_that);case CloseCoordinationStepView_HideAndPromptNext() when hideAndPromptNext != null:
return hideAndPromptNext(_that);case CloseCoordinationStepView_CommitTerminate() when commitTerminate != null:
return commitTerminate(_that);case CloseCoordinationStepView_AbortTerminate() when abortTerminate != null:
return abortTerminate(_that);case CloseCoordinationStepView_StartQueuedTermination() when startQueuedTermination != null:
return startQueuedTermination(_that);case CloseCoordinationStepView_NoOp() when noOp != null:
return noOp(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( CloseCoordinationStepView_PromptWindow value)  promptWindow,required TResult Function( CloseCoordinationStepView_HideAndPromptNext value)  hideAndPromptNext,required TResult Function( CloseCoordinationStepView_CommitTerminate value)  commitTerminate,required TResult Function( CloseCoordinationStepView_AbortTerminate value)  abortTerminate,required TResult Function( CloseCoordinationStepView_StartQueuedTermination value)  startQueuedTermination,required TResult Function( CloseCoordinationStepView_NoOp value)  noOp,}){
final _that = this;
switch (_that) {
case CloseCoordinationStepView_PromptWindow():
return promptWindow(_that);case CloseCoordinationStepView_HideAndPromptNext():
return hideAndPromptNext(_that);case CloseCoordinationStepView_CommitTerminate():
return commitTerminate(_that);case CloseCoordinationStepView_AbortTerminate():
return abortTerminate(_that);case CloseCoordinationStepView_StartQueuedTermination():
return startQueuedTermination(_that);case CloseCoordinationStepView_NoOp():
return noOp(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( CloseCoordinationStepView_PromptWindow value)?  promptWindow,TResult? Function( CloseCoordinationStepView_HideAndPromptNext value)?  hideAndPromptNext,TResult? Function( CloseCoordinationStepView_CommitTerminate value)?  commitTerminate,TResult? Function( CloseCoordinationStepView_AbortTerminate value)?  abortTerminate,TResult? Function( CloseCoordinationStepView_StartQueuedTermination value)?  startQueuedTermination,TResult? Function( CloseCoordinationStepView_NoOp value)?  noOp,}){
final _that = this;
switch (_that) {
case CloseCoordinationStepView_PromptWindow() when promptWindow != null:
return promptWindow(_that);case CloseCoordinationStepView_HideAndPromptNext() when hideAndPromptNext != null:
return hideAndPromptNext(_that);case CloseCoordinationStepView_CommitTerminate() when commitTerminate != null:
return commitTerminate(_that);case CloseCoordinationStepView_AbortTerminate() when abortTerminate != null:
return abortTerminate(_that);case CloseCoordinationStepView_StartQueuedTermination() when startQueuedTermination != null:
return startQueuedTermination(_that);case CloseCoordinationStepView_NoOp() when noOp != null:
return noOp(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String requestId,  String windowId,  CloseScopeView scope,  BigInt timeoutMs)?  promptWindow,TResult Function( String hideWindowId,  String requestId,  String nextWindowId,  CloseScopeView scope,  BigInt timeoutMs)?  hideAndPromptNext,TResult Function( List<String> closeWindowIds)?  commitTerminate,TResult Function( List<String> restoreWindowIds)?  abortTerminate,TResult Function()?  startQueuedTermination,TResult Function()?  noOp,required TResult orElse(),}) {final _that = this;
switch (_that) {
case CloseCoordinationStepView_PromptWindow() when promptWindow != null:
return promptWindow(_that.requestId,_that.windowId,_that.scope,_that.timeoutMs);case CloseCoordinationStepView_HideAndPromptNext() when hideAndPromptNext != null:
return hideAndPromptNext(_that.hideWindowId,_that.requestId,_that.nextWindowId,_that.scope,_that.timeoutMs);case CloseCoordinationStepView_CommitTerminate() when commitTerminate != null:
return commitTerminate(_that.closeWindowIds);case CloseCoordinationStepView_AbortTerminate() when abortTerminate != null:
return abortTerminate(_that.restoreWindowIds);case CloseCoordinationStepView_StartQueuedTermination() when startQueuedTermination != null:
return startQueuedTermination();case CloseCoordinationStepView_NoOp() when noOp != null:
return noOp();case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String requestId,  String windowId,  CloseScopeView scope,  BigInt timeoutMs)  promptWindow,required TResult Function( String hideWindowId,  String requestId,  String nextWindowId,  CloseScopeView scope,  BigInt timeoutMs)  hideAndPromptNext,required TResult Function( List<String> closeWindowIds)  commitTerminate,required TResult Function( List<String> restoreWindowIds)  abortTerminate,required TResult Function()  startQueuedTermination,required TResult Function()  noOp,}) {final _that = this;
switch (_that) {
case CloseCoordinationStepView_PromptWindow():
return promptWindow(_that.requestId,_that.windowId,_that.scope,_that.timeoutMs);case CloseCoordinationStepView_HideAndPromptNext():
return hideAndPromptNext(_that.hideWindowId,_that.requestId,_that.nextWindowId,_that.scope,_that.timeoutMs);case CloseCoordinationStepView_CommitTerminate():
return commitTerminate(_that.closeWindowIds);case CloseCoordinationStepView_AbortTerminate():
return abortTerminate(_that.restoreWindowIds);case CloseCoordinationStepView_StartQueuedTermination():
return startQueuedTermination();case CloseCoordinationStepView_NoOp():
return noOp();}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String requestId,  String windowId,  CloseScopeView scope,  BigInt timeoutMs)?  promptWindow,TResult? Function( String hideWindowId,  String requestId,  String nextWindowId,  CloseScopeView scope,  BigInt timeoutMs)?  hideAndPromptNext,TResult? Function( List<String> closeWindowIds)?  commitTerminate,TResult? Function( List<String> restoreWindowIds)?  abortTerminate,TResult? Function()?  startQueuedTermination,TResult? Function()?  noOp,}) {final _that = this;
switch (_that) {
case CloseCoordinationStepView_PromptWindow() when promptWindow != null:
return promptWindow(_that.requestId,_that.windowId,_that.scope,_that.timeoutMs);case CloseCoordinationStepView_HideAndPromptNext() when hideAndPromptNext != null:
return hideAndPromptNext(_that.hideWindowId,_that.requestId,_that.nextWindowId,_that.scope,_that.timeoutMs);case CloseCoordinationStepView_CommitTerminate() when commitTerminate != null:
return commitTerminate(_that.closeWindowIds);case CloseCoordinationStepView_AbortTerminate() when abortTerminate != null:
return abortTerminate(_that.restoreWindowIds);case CloseCoordinationStepView_StartQueuedTermination() when startQueuedTermination != null:
return startQueuedTermination();case CloseCoordinationStepView_NoOp() when noOp != null:
return noOp();case _:
  return null;

}
}

}

/// @nodoc


class CloseCoordinationStepView_PromptWindow extends CloseCoordinationStepView {
  const CloseCoordinationStepView_PromptWindow({required this.requestId, required this.windowId, required this.scope, required this.timeoutMs}): super._();
  

 final  String requestId;
 final  String windowId;
 final  CloseScopeView scope;
 final  BigInt timeoutMs;

/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseCoordinationStepView_PromptWindowCopyWith<CloseCoordinationStepView_PromptWindow> get copyWith => _$CloseCoordinationStepView_PromptWindowCopyWithImpl<CloseCoordinationStepView_PromptWindow>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseCoordinationStepView_PromptWindow&&(identical(other.requestId, requestId) || other.requestId == requestId)&&(identical(other.windowId, windowId) || other.windowId == windowId)&&(identical(other.scope, scope) || other.scope == scope)&&(identical(other.timeoutMs, timeoutMs) || other.timeoutMs == timeoutMs));
}


@override
int get hashCode => Object.hash(runtimeType,requestId,windowId,scope,timeoutMs);

@override
String toString() {
  return 'CloseCoordinationStepView.promptWindow(requestId: $requestId, windowId: $windowId, scope: $scope, timeoutMs: $timeoutMs)';
}


}

/// @nodoc
abstract mixin class $CloseCoordinationStepView_PromptWindowCopyWith<$Res> implements $CloseCoordinationStepViewCopyWith<$Res> {
  factory $CloseCoordinationStepView_PromptWindowCopyWith(CloseCoordinationStepView_PromptWindow value, $Res Function(CloseCoordinationStepView_PromptWindow) _then) = _$CloseCoordinationStepView_PromptWindowCopyWithImpl;
@useResult
$Res call({
 String requestId, String windowId, CloseScopeView scope, BigInt timeoutMs
});




}
/// @nodoc
class _$CloseCoordinationStepView_PromptWindowCopyWithImpl<$Res>
    implements $CloseCoordinationStepView_PromptWindowCopyWith<$Res> {
  _$CloseCoordinationStepView_PromptWindowCopyWithImpl(this._self, this._then);

  final CloseCoordinationStepView_PromptWindow _self;
  final $Res Function(CloseCoordinationStepView_PromptWindow) _then;

/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? requestId = null,Object? windowId = null,Object? scope = null,Object? timeoutMs = null,}) {
  return _then(CloseCoordinationStepView_PromptWindow(
requestId: null == requestId ? _self.requestId : requestId // ignore: cast_nullable_to_non_nullable
as String,windowId: null == windowId ? _self.windowId : windowId // ignore: cast_nullable_to_non_nullable
as String,scope: null == scope ? _self.scope : scope // ignore: cast_nullable_to_non_nullable
as CloseScopeView,timeoutMs: null == timeoutMs ? _self.timeoutMs : timeoutMs // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class CloseCoordinationStepView_HideAndPromptNext extends CloseCoordinationStepView {
  const CloseCoordinationStepView_HideAndPromptNext({required this.hideWindowId, required this.requestId, required this.nextWindowId, required this.scope, required this.timeoutMs}): super._();
  

 final  String hideWindowId;
 final  String requestId;
 final  String nextWindowId;
 final  CloseScopeView scope;
 final  BigInt timeoutMs;

/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseCoordinationStepView_HideAndPromptNextCopyWith<CloseCoordinationStepView_HideAndPromptNext> get copyWith => _$CloseCoordinationStepView_HideAndPromptNextCopyWithImpl<CloseCoordinationStepView_HideAndPromptNext>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseCoordinationStepView_HideAndPromptNext&&(identical(other.hideWindowId, hideWindowId) || other.hideWindowId == hideWindowId)&&(identical(other.requestId, requestId) || other.requestId == requestId)&&(identical(other.nextWindowId, nextWindowId) || other.nextWindowId == nextWindowId)&&(identical(other.scope, scope) || other.scope == scope)&&(identical(other.timeoutMs, timeoutMs) || other.timeoutMs == timeoutMs));
}


@override
int get hashCode => Object.hash(runtimeType,hideWindowId,requestId,nextWindowId,scope,timeoutMs);

@override
String toString() {
  return 'CloseCoordinationStepView.hideAndPromptNext(hideWindowId: $hideWindowId, requestId: $requestId, nextWindowId: $nextWindowId, scope: $scope, timeoutMs: $timeoutMs)';
}


}

/// @nodoc
abstract mixin class $CloseCoordinationStepView_HideAndPromptNextCopyWith<$Res> implements $CloseCoordinationStepViewCopyWith<$Res> {
  factory $CloseCoordinationStepView_HideAndPromptNextCopyWith(CloseCoordinationStepView_HideAndPromptNext value, $Res Function(CloseCoordinationStepView_HideAndPromptNext) _then) = _$CloseCoordinationStepView_HideAndPromptNextCopyWithImpl;
@useResult
$Res call({
 String hideWindowId, String requestId, String nextWindowId, CloseScopeView scope, BigInt timeoutMs
});




}
/// @nodoc
class _$CloseCoordinationStepView_HideAndPromptNextCopyWithImpl<$Res>
    implements $CloseCoordinationStepView_HideAndPromptNextCopyWith<$Res> {
  _$CloseCoordinationStepView_HideAndPromptNextCopyWithImpl(this._self, this._then);

  final CloseCoordinationStepView_HideAndPromptNext _self;
  final $Res Function(CloseCoordinationStepView_HideAndPromptNext) _then;

/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? hideWindowId = null,Object? requestId = null,Object? nextWindowId = null,Object? scope = null,Object? timeoutMs = null,}) {
  return _then(CloseCoordinationStepView_HideAndPromptNext(
hideWindowId: null == hideWindowId ? _self.hideWindowId : hideWindowId // ignore: cast_nullable_to_non_nullable
as String,requestId: null == requestId ? _self.requestId : requestId // ignore: cast_nullable_to_non_nullable
as String,nextWindowId: null == nextWindowId ? _self.nextWindowId : nextWindowId // ignore: cast_nullable_to_non_nullable
as String,scope: null == scope ? _self.scope : scope // ignore: cast_nullable_to_non_nullable
as CloseScopeView,timeoutMs: null == timeoutMs ? _self.timeoutMs : timeoutMs // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class CloseCoordinationStepView_CommitTerminate extends CloseCoordinationStepView {
  const CloseCoordinationStepView_CommitTerminate({required  List<String> closeWindowIds}): _closeWindowIds = closeWindowIds,super._();
  

 final  List<String> _closeWindowIds;
 List<String> get closeWindowIds {
  if (_closeWindowIds is EqualUnmodifiableListView) return _closeWindowIds;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_closeWindowIds);
}


/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseCoordinationStepView_CommitTerminateCopyWith<CloseCoordinationStepView_CommitTerminate> get copyWith => _$CloseCoordinationStepView_CommitTerminateCopyWithImpl<CloseCoordinationStepView_CommitTerminate>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseCoordinationStepView_CommitTerminate&&const DeepCollectionEquality().equals(other._closeWindowIds, _closeWindowIds));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(_closeWindowIds));

@override
String toString() {
  return 'CloseCoordinationStepView.commitTerminate(closeWindowIds: $closeWindowIds)';
}


}

/// @nodoc
abstract mixin class $CloseCoordinationStepView_CommitTerminateCopyWith<$Res> implements $CloseCoordinationStepViewCopyWith<$Res> {
  factory $CloseCoordinationStepView_CommitTerminateCopyWith(CloseCoordinationStepView_CommitTerminate value, $Res Function(CloseCoordinationStepView_CommitTerminate) _then) = _$CloseCoordinationStepView_CommitTerminateCopyWithImpl;
@useResult
$Res call({
 List<String> closeWindowIds
});




}
/// @nodoc
class _$CloseCoordinationStepView_CommitTerminateCopyWithImpl<$Res>
    implements $CloseCoordinationStepView_CommitTerminateCopyWith<$Res> {
  _$CloseCoordinationStepView_CommitTerminateCopyWithImpl(this._self, this._then);

  final CloseCoordinationStepView_CommitTerminate _self;
  final $Res Function(CloseCoordinationStepView_CommitTerminate) _then;

/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? closeWindowIds = null,}) {
  return _then(CloseCoordinationStepView_CommitTerminate(
closeWindowIds: null == closeWindowIds ? _self._closeWindowIds : closeWindowIds // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}


}

/// @nodoc


class CloseCoordinationStepView_AbortTerminate extends CloseCoordinationStepView {
  const CloseCoordinationStepView_AbortTerminate({required  List<String> restoreWindowIds}): _restoreWindowIds = restoreWindowIds,super._();
  

 final  List<String> _restoreWindowIds;
 List<String> get restoreWindowIds {
  if (_restoreWindowIds is EqualUnmodifiableListView) return _restoreWindowIds;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_restoreWindowIds);
}


/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseCoordinationStepView_AbortTerminateCopyWith<CloseCoordinationStepView_AbortTerminate> get copyWith => _$CloseCoordinationStepView_AbortTerminateCopyWithImpl<CloseCoordinationStepView_AbortTerminate>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseCoordinationStepView_AbortTerminate&&const DeepCollectionEquality().equals(other._restoreWindowIds, _restoreWindowIds));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(_restoreWindowIds));

@override
String toString() {
  return 'CloseCoordinationStepView.abortTerminate(restoreWindowIds: $restoreWindowIds)';
}


}

/// @nodoc
abstract mixin class $CloseCoordinationStepView_AbortTerminateCopyWith<$Res> implements $CloseCoordinationStepViewCopyWith<$Res> {
  factory $CloseCoordinationStepView_AbortTerminateCopyWith(CloseCoordinationStepView_AbortTerminate value, $Res Function(CloseCoordinationStepView_AbortTerminate) _then) = _$CloseCoordinationStepView_AbortTerminateCopyWithImpl;
@useResult
$Res call({
 List<String> restoreWindowIds
});




}
/// @nodoc
class _$CloseCoordinationStepView_AbortTerminateCopyWithImpl<$Res>
    implements $CloseCoordinationStepView_AbortTerminateCopyWith<$Res> {
  _$CloseCoordinationStepView_AbortTerminateCopyWithImpl(this._self, this._then);

  final CloseCoordinationStepView_AbortTerminate _self;
  final $Res Function(CloseCoordinationStepView_AbortTerminate) _then;

/// Create a copy of CloseCoordinationStepView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? restoreWindowIds = null,}) {
  return _then(CloseCoordinationStepView_AbortTerminate(
restoreWindowIds: null == restoreWindowIds ? _self._restoreWindowIds : restoreWindowIds // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}


}

/// @nodoc


class CloseCoordinationStepView_StartQueuedTermination extends CloseCoordinationStepView {
  const CloseCoordinationStepView_StartQueuedTermination(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseCoordinationStepView_StartQueuedTermination);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CloseCoordinationStepView.startQueuedTermination()';
}


}




/// @nodoc


class CloseCoordinationStepView_NoOp extends CloseCoordinationStepView {
  const CloseCoordinationStepView_NoOp(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseCoordinationStepView_NoOp);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CloseCoordinationStepView.noOp()';
}


}




/// @nodoc
mixin _$CloseReplyView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CloseReplyView()';
}


}

/// @nodoc
class $CloseReplyViewCopyWith<$Res>  {
$CloseReplyViewCopyWith(CloseReplyView _, $Res Function(CloseReplyView) __);
}


/// Adds pattern-matching-related methods to [CloseReplyView].
extension CloseReplyViewPatterns on CloseReplyView {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( CloseReplyView_Allow value)?  allow,TResult Function( CloseReplyView_Cancel value)?  cancel,TResult Function( CloseReplyView_Confirm value)?  confirm,TResult Function( CloseReplyView_StartSave value)?  startSave,TResult Function( CloseReplyView_WaitForSave value)?  waitForSave,required TResult orElse(),}){
final _that = this;
switch (_that) {
case CloseReplyView_Allow() when allow != null:
return allow(_that);case CloseReplyView_Cancel() when cancel != null:
return cancel(_that);case CloseReplyView_Confirm() when confirm != null:
return confirm(_that);case CloseReplyView_StartSave() when startSave != null:
return startSave(_that);case CloseReplyView_WaitForSave() when waitForSave != null:
return waitForSave(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( CloseReplyView_Allow value)  allow,required TResult Function( CloseReplyView_Cancel value)  cancel,required TResult Function( CloseReplyView_Confirm value)  confirm,required TResult Function( CloseReplyView_StartSave value)  startSave,required TResult Function( CloseReplyView_WaitForSave value)  waitForSave,}){
final _that = this;
switch (_that) {
case CloseReplyView_Allow():
return allow(_that);case CloseReplyView_Cancel():
return cancel(_that);case CloseReplyView_Confirm():
return confirm(_that);case CloseReplyView_StartSave():
return startSave(_that);case CloseReplyView_WaitForSave():
return waitForSave(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( CloseReplyView_Allow value)?  allow,TResult? Function( CloseReplyView_Cancel value)?  cancel,TResult? Function( CloseReplyView_Confirm value)?  confirm,TResult? Function( CloseReplyView_StartSave value)?  startSave,TResult? Function( CloseReplyView_WaitForSave value)?  waitForSave,}){
final _that = this;
switch (_that) {
case CloseReplyView_Allow() when allow != null:
return allow(_that);case CloseReplyView_Cancel() when cancel != null:
return cancel(_that);case CloseReplyView_Confirm() when confirm != null:
return confirm(_that);case CloseReplyView_StartSave() when startSave != null:
return startSave(_that);case CloseReplyView_WaitForSave() when waitForSave != null:
return waitForSave(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( ReplyView reply)?  allow,TResult Function()?  cancel,TResult Function( bool canSave)?  confirm,TResult Function( ReplyView reply)?  startSave,TResult Function()?  waitForSave,required TResult orElse(),}) {final _that = this;
switch (_that) {
case CloseReplyView_Allow() when allow != null:
return allow(_that.reply);case CloseReplyView_Cancel() when cancel != null:
return cancel();case CloseReplyView_Confirm() when confirm != null:
return confirm(_that.canSave);case CloseReplyView_StartSave() when startSave != null:
return startSave(_that.reply);case CloseReplyView_WaitForSave() when waitForSave != null:
return waitForSave();case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( ReplyView reply)  allow,required TResult Function()  cancel,required TResult Function( bool canSave)  confirm,required TResult Function( ReplyView reply)  startSave,required TResult Function()  waitForSave,}) {final _that = this;
switch (_that) {
case CloseReplyView_Allow():
return allow(_that.reply);case CloseReplyView_Cancel():
return cancel();case CloseReplyView_Confirm():
return confirm(_that.canSave);case CloseReplyView_StartSave():
return startSave(_that.reply);case CloseReplyView_WaitForSave():
return waitForSave();}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( ReplyView reply)?  allow,TResult? Function()?  cancel,TResult? Function( bool canSave)?  confirm,TResult? Function( ReplyView reply)?  startSave,TResult? Function()?  waitForSave,}) {final _that = this;
switch (_that) {
case CloseReplyView_Allow() when allow != null:
return allow(_that.reply);case CloseReplyView_Cancel() when cancel != null:
return cancel();case CloseReplyView_Confirm() when confirm != null:
return confirm(_that.canSave);case CloseReplyView_StartSave() when startSave != null:
return startSave(_that.reply);case CloseReplyView_WaitForSave() when waitForSave != null:
return waitForSave();case _:
  return null;

}
}

}

/// @nodoc


class CloseReplyView_Allow extends CloseReplyView {
  const CloseReplyView_Allow({required this.reply}): super._();
  

 final  ReplyView reply;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseReplyView_AllowCopyWith<CloseReplyView_Allow> get copyWith => _$CloseReplyView_AllowCopyWithImpl<CloseReplyView_Allow>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView_Allow&&(identical(other.reply, reply) || other.reply == reply));
}


@override
int get hashCode => Object.hash(runtimeType,reply);

@override
String toString() {
  return 'CloseReplyView.allow(reply: $reply)';
}


}

/// @nodoc
abstract mixin class $CloseReplyView_AllowCopyWith<$Res> implements $CloseReplyViewCopyWith<$Res> {
  factory $CloseReplyView_AllowCopyWith(CloseReplyView_Allow value, $Res Function(CloseReplyView_Allow) _then) = _$CloseReplyView_AllowCopyWithImpl;
@useResult
$Res call({
 ReplyView reply
});




}
/// @nodoc
class _$CloseReplyView_AllowCopyWithImpl<$Res>
    implements $CloseReplyView_AllowCopyWith<$Res> {
  _$CloseReplyView_AllowCopyWithImpl(this._self, this._then);

  final CloseReplyView_Allow _self;
  final $Res Function(CloseReplyView_Allow) _then;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reply = null,}) {
  return _then(CloseReplyView_Allow(
reply: null == reply ? _self.reply : reply // ignore: cast_nullable_to_non_nullable
as ReplyView,
  ));
}


}

/// @nodoc


class CloseReplyView_Cancel extends CloseReplyView {
  const CloseReplyView_Cancel(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView_Cancel);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CloseReplyView.cancel()';
}


}




/// @nodoc


class CloseReplyView_Confirm extends CloseReplyView {
  const CloseReplyView_Confirm({required this.canSave}): super._();
  

 final  bool canSave;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseReplyView_ConfirmCopyWith<CloseReplyView_Confirm> get copyWith => _$CloseReplyView_ConfirmCopyWithImpl<CloseReplyView_Confirm>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView_Confirm&&(identical(other.canSave, canSave) || other.canSave == canSave));
}


@override
int get hashCode => Object.hash(runtimeType,canSave);

@override
String toString() {
  return 'CloseReplyView.confirm(canSave: $canSave)';
}


}

/// @nodoc
abstract mixin class $CloseReplyView_ConfirmCopyWith<$Res> implements $CloseReplyViewCopyWith<$Res> {
  factory $CloseReplyView_ConfirmCopyWith(CloseReplyView_Confirm value, $Res Function(CloseReplyView_Confirm) _then) = _$CloseReplyView_ConfirmCopyWithImpl;
@useResult
$Res call({
 bool canSave
});




}
/// @nodoc
class _$CloseReplyView_ConfirmCopyWithImpl<$Res>
    implements $CloseReplyView_ConfirmCopyWith<$Res> {
  _$CloseReplyView_ConfirmCopyWithImpl(this._self, this._then);

  final CloseReplyView_Confirm _self;
  final $Res Function(CloseReplyView_Confirm) _then;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? canSave = null,}) {
  return _then(CloseReplyView_Confirm(
canSave: null == canSave ? _self.canSave : canSave // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class CloseReplyView_StartSave extends CloseReplyView {
  const CloseReplyView_StartSave({required this.reply}): super._();
  

 final  ReplyView reply;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseReplyView_StartSaveCopyWith<CloseReplyView_StartSave> get copyWith => _$CloseReplyView_StartSaveCopyWithImpl<CloseReplyView_StartSave>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView_StartSave&&(identical(other.reply, reply) || other.reply == reply));
}


@override
int get hashCode => Object.hash(runtimeType,reply);

@override
String toString() {
  return 'CloseReplyView.startSave(reply: $reply)';
}


}

/// @nodoc
abstract mixin class $CloseReplyView_StartSaveCopyWith<$Res> implements $CloseReplyViewCopyWith<$Res> {
  factory $CloseReplyView_StartSaveCopyWith(CloseReplyView_StartSave value, $Res Function(CloseReplyView_StartSave) _then) = _$CloseReplyView_StartSaveCopyWithImpl;
@useResult
$Res call({
 ReplyView reply
});




}
/// @nodoc
class _$CloseReplyView_StartSaveCopyWithImpl<$Res>
    implements $CloseReplyView_StartSaveCopyWith<$Res> {
  _$CloseReplyView_StartSaveCopyWithImpl(this._self, this._then);

  final CloseReplyView_StartSave _self;
  final $Res Function(CloseReplyView_StartSave) _then;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reply = null,}) {
  return _then(CloseReplyView_StartSave(
reply: null == reply ? _self.reply : reply // ignore: cast_nullable_to_non_nullable
as ReplyView,
  ));
}


}

/// @nodoc


class CloseReplyView_WaitForSave extends CloseReplyView {
  const CloseReplyView_WaitForSave(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView_WaitForSave);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CloseReplyView.waitForSave()';
}


}




// dart format on
