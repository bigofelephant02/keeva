// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'autofill.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$SystemAutofillQueryResultView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SystemAutofillQueryResultView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SystemAutofillQueryResultView()';
}


}

/// @nodoc
class $SystemAutofillQueryResultViewCopyWith<$Res>  {
$SystemAutofillQueryResultViewCopyWith(SystemAutofillQueryResultView _, $Res Function(SystemAutofillQueryResultView) __);
}


/// Adds pattern-matching-related methods to [SystemAutofillQueryResultView].
extension SystemAutofillQueryResultViewPatterns on SystemAutofillQueryResultView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( SystemAutofillQueryResultView_Locked value)?  locked,TResult Function( SystemAutofillQueryResultView_Candidates value)?  candidates,required TResult orElse(),}){
final _that = this;
switch (_that) {
case SystemAutofillQueryResultView_Locked() when locked != null:
return locked(_that);case SystemAutofillQueryResultView_Candidates() when candidates != null:
return candidates(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( SystemAutofillQueryResultView_Locked value)  locked,required TResult Function( SystemAutofillQueryResultView_Candidates value)  candidates,}){
final _that = this;
switch (_that) {
case SystemAutofillQueryResultView_Locked():
return locked(_that);case SystemAutofillQueryResultView_Candidates():
return candidates(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( SystemAutofillQueryResultView_Locked value)?  locked,TResult? Function( SystemAutofillQueryResultView_Candidates value)?  candidates,}){
final _that = this;
switch (_that) {
case SystemAutofillQueryResultView_Locked() when locked != null:
return locked(_that);case SystemAutofillQueryResultView_Candidates() when candidates != null:
return candidates(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( bool hasTargetVault)?  locked,TResult Function( String targetLabel,  bool showAppSearch,  List<SystemAutofillCandidateView> items)?  candidates,required TResult orElse(),}) {final _that = this;
switch (_that) {
case SystemAutofillQueryResultView_Locked() when locked != null:
return locked(_that.hasTargetVault);case SystemAutofillQueryResultView_Candidates() when candidates != null:
return candidates(_that.targetLabel,_that.showAppSearch,_that.items);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( bool hasTargetVault)  locked,required TResult Function( String targetLabel,  bool showAppSearch,  List<SystemAutofillCandidateView> items)  candidates,}) {final _that = this;
switch (_that) {
case SystemAutofillQueryResultView_Locked():
return locked(_that.hasTargetVault);case SystemAutofillQueryResultView_Candidates():
return candidates(_that.targetLabel,_that.showAppSearch,_that.items);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( bool hasTargetVault)?  locked,TResult? Function( String targetLabel,  bool showAppSearch,  List<SystemAutofillCandidateView> items)?  candidates,}) {final _that = this;
switch (_that) {
case SystemAutofillQueryResultView_Locked() when locked != null:
return locked(_that.hasTargetVault);case SystemAutofillQueryResultView_Candidates() when candidates != null:
return candidates(_that.targetLabel,_that.showAppSearch,_that.items);case _:
  return null;

}
}

}

/// @nodoc


class SystemAutofillQueryResultView_Locked extends SystemAutofillQueryResultView {
  const SystemAutofillQueryResultView_Locked({required this.hasTargetVault}): super._();
  

 final  bool hasTargetVault;

/// Create a copy of SystemAutofillQueryResultView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SystemAutofillQueryResultView_LockedCopyWith<SystemAutofillQueryResultView_Locked> get copyWith => _$SystemAutofillQueryResultView_LockedCopyWithImpl<SystemAutofillQueryResultView_Locked>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SystemAutofillQueryResultView_Locked&&(identical(other.hasTargetVault, hasTargetVault) || other.hasTargetVault == hasTargetVault));
}


@override
int get hashCode => Object.hash(runtimeType,hasTargetVault);

@override
String toString() {
  return 'SystemAutofillQueryResultView.locked(hasTargetVault: $hasTargetVault)';
}


}

/// @nodoc
abstract mixin class $SystemAutofillQueryResultView_LockedCopyWith<$Res> implements $SystemAutofillQueryResultViewCopyWith<$Res> {
  factory $SystemAutofillQueryResultView_LockedCopyWith(SystemAutofillQueryResultView_Locked value, $Res Function(SystemAutofillQueryResultView_Locked) _then) = _$SystemAutofillQueryResultView_LockedCopyWithImpl;
@useResult
$Res call({
 bool hasTargetVault
});




}
/// @nodoc
class _$SystemAutofillQueryResultView_LockedCopyWithImpl<$Res>
    implements $SystemAutofillQueryResultView_LockedCopyWith<$Res> {
  _$SystemAutofillQueryResultView_LockedCopyWithImpl(this._self, this._then);

  final SystemAutofillQueryResultView_Locked _self;
  final $Res Function(SystemAutofillQueryResultView_Locked) _then;

/// Create a copy of SystemAutofillQueryResultView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? hasTargetVault = null,}) {
  return _then(SystemAutofillQueryResultView_Locked(
hasTargetVault: null == hasTargetVault ? _self.hasTargetVault : hasTargetVault // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class SystemAutofillQueryResultView_Candidates extends SystemAutofillQueryResultView {
  const SystemAutofillQueryResultView_Candidates({required this.targetLabel, required this.showAppSearch, required  List<SystemAutofillCandidateView> items}): _items = items,super._();
  

 final  String targetLabel;
 final  bool showAppSearch;
 final  List<SystemAutofillCandidateView> _items;
 List<SystemAutofillCandidateView> get items {
  if (_items is EqualUnmodifiableListView) return _items;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_items);
}


/// Create a copy of SystemAutofillQueryResultView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SystemAutofillQueryResultView_CandidatesCopyWith<SystemAutofillQueryResultView_Candidates> get copyWith => _$SystemAutofillQueryResultView_CandidatesCopyWithImpl<SystemAutofillQueryResultView_Candidates>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SystemAutofillQueryResultView_Candidates&&(identical(other.targetLabel, targetLabel) || other.targetLabel == targetLabel)&&(identical(other.showAppSearch, showAppSearch) || other.showAppSearch == showAppSearch)&&const DeepCollectionEquality().equals(other._items, _items));
}


@override
int get hashCode => Object.hash(runtimeType,targetLabel,showAppSearch,const DeepCollectionEquality().hash(_items));

@override
String toString() {
  return 'SystemAutofillQueryResultView.candidates(targetLabel: $targetLabel, showAppSearch: $showAppSearch, items: $items)';
}


}

/// @nodoc
abstract mixin class $SystemAutofillQueryResultView_CandidatesCopyWith<$Res> implements $SystemAutofillQueryResultViewCopyWith<$Res> {
  factory $SystemAutofillQueryResultView_CandidatesCopyWith(SystemAutofillQueryResultView_Candidates value, $Res Function(SystemAutofillQueryResultView_Candidates) _then) = _$SystemAutofillQueryResultView_CandidatesCopyWithImpl;
@useResult
$Res call({
 String targetLabel, bool showAppSearch, List<SystemAutofillCandidateView> items
});




}
/// @nodoc
class _$SystemAutofillQueryResultView_CandidatesCopyWithImpl<$Res>
    implements $SystemAutofillQueryResultView_CandidatesCopyWith<$Res> {
  _$SystemAutofillQueryResultView_CandidatesCopyWithImpl(this._self, this._then);

  final SystemAutofillQueryResultView_Candidates _self;
  final $Res Function(SystemAutofillQueryResultView_Candidates) _then;

/// Create a copy of SystemAutofillQueryResultView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? targetLabel = null,Object? showAppSearch = null,Object? items = null,}) {
  return _then(SystemAutofillQueryResultView_Candidates(
targetLabel: null == targetLabel ? _self.targetLabel : targetLabel // ignore: cast_nullable_to_non_nullable
as String,showAppSearch: null == showAppSearch ? _self.showAppSearch : showAppSearch // ignore: cast_nullable_to_non_nullable
as bool,items: null == items ? _self._items : items // ignore: cast_nullable_to_non_nullable
as List<SystemAutofillCandidateView>,
  ));
}


}

/// @nodoc
mixin _$WebTotpBindPhaseView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindPhaseView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebTotpBindPhaseView()';
}


}

/// @nodoc
class $WebTotpBindPhaseViewCopyWith<$Res>  {
$WebTotpBindPhaseViewCopyWith(WebTotpBindPhaseView _, $Res Function(WebTotpBindPhaseView) __);
}


/// Adds pattern-matching-related methods to [WebTotpBindPhaseView].
extension WebTotpBindPhaseViewPatterns on WebTotpBindPhaseView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( WebTotpBindPhaseView_PendingConfirm value)?  pendingConfirm,TResult Function( WebTotpBindPhaseView_Saving value)?  saving,TResult Function( WebTotpBindPhaseView_ReadbackUncertain value)?  readbackUncertain,TResult Function( WebTotpBindPhaseView_Completed value)?  completed,TResult Function( WebTotpBindPhaseView_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case WebTotpBindPhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm(_that);case WebTotpBindPhaseView_Saving() when saving != null:
return saving(_that);case WebTotpBindPhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain(_that);case WebTotpBindPhaseView_Completed() when completed != null:
return completed(_that);case WebTotpBindPhaseView_Failed() when failed != null:
return failed(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( WebTotpBindPhaseView_PendingConfirm value)  pendingConfirm,required TResult Function( WebTotpBindPhaseView_Saving value)  saving,required TResult Function( WebTotpBindPhaseView_ReadbackUncertain value)  readbackUncertain,required TResult Function( WebTotpBindPhaseView_Completed value)  completed,required TResult Function( WebTotpBindPhaseView_Failed value)  failed,}){
final _that = this;
switch (_that) {
case WebTotpBindPhaseView_PendingConfirm():
return pendingConfirm(_that);case WebTotpBindPhaseView_Saving():
return saving(_that);case WebTotpBindPhaseView_ReadbackUncertain():
return readbackUncertain(_that);case WebTotpBindPhaseView_Completed():
return completed(_that);case WebTotpBindPhaseView_Failed():
return failed(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( WebTotpBindPhaseView_PendingConfirm value)?  pendingConfirm,TResult? Function( WebTotpBindPhaseView_Saving value)?  saving,TResult? Function( WebTotpBindPhaseView_ReadbackUncertain value)?  readbackUncertain,TResult? Function( WebTotpBindPhaseView_Completed value)?  completed,TResult? Function( WebTotpBindPhaseView_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case WebTotpBindPhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm(_that);case WebTotpBindPhaseView_Saving() when saving != null:
return saving(_that);case WebTotpBindPhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain(_that);case WebTotpBindPhaseView_Completed() when completed != null:
return completed(_that);case WebTotpBindPhaseView_Failed() when failed != null:
return failed(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  pendingConfirm,TResult Function()?  saving,TResult Function()?  readbackUncertain,TResult Function( String entryId,  String groupId,  bool? filled)?  completed,TResult Function( WebTotpBindErrorView error)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case WebTotpBindPhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm();case WebTotpBindPhaseView_Saving() when saving != null:
return saving();case WebTotpBindPhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain();case WebTotpBindPhaseView_Completed() when completed != null:
return completed(_that.entryId,_that.groupId,_that.filled);case WebTotpBindPhaseView_Failed() when failed != null:
return failed(_that.error);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  pendingConfirm,required TResult Function()  saving,required TResult Function()  readbackUncertain,required TResult Function( String entryId,  String groupId,  bool? filled)  completed,required TResult Function( WebTotpBindErrorView error)  failed,}) {final _that = this;
switch (_that) {
case WebTotpBindPhaseView_PendingConfirm():
return pendingConfirm();case WebTotpBindPhaseView_Saving():
return saving();case WebTotpBindPhaseView_ReadbackUncertain():
return readbackUncertain();case WebTotpBindPhaseView_Completed():
return completed(_that.entryId,_that.groupId,_that.filled);case WebTotpBindPhaseView_Failed():
return failed(_that.error);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  pendingConfirm,TResult? Function()?  saving,TResult? Function()?  readbackUncertain,TResult? Function( String entryId,  String groupId,  bool? filled)?  completed,TResult? Function( WebTotpBindErrorView error)?  failed,}) {final _that = this;
switch (_that) {
case WebTotpBindPhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm();case WebTotpBindPhaseView_Saving() when saving != null:
return saving();case WebTotpBindPhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain();case WebTotpBindPhaseView_Completed() when completed != null:
return completed(_that.entryId,_that.groupId,_that.filled);case WebTotpBindPhaseView_Failed() when failed != null:
return failed(_that.error);case _:
  return null;

}
}

}

/// @nodoc


class WebTotpBindPhaseView_PendingConfirm extends WebTotpBindPhaseView {
  const WebTotpBindPhaseView_PendingConfirm(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindPhaseView_PendingConfirm);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebTotpBindPhaseView.pendingConfirm()';
}


}




/// @nodoc


class WebTotpBindPhaseView_Saving extends WebTotpBindPhaseView {
  const WebTotpBindPhaseView_Saving(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindPhaseView_Saving);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebTotpBindPhaseView.saving()';
}


}




/// @nodoc


class WebTotpBindPhaseView_ReadbackUncertain extends WebTotpBindPhaseView {
  const WebTotpBindPhaseView_ReadbackUncertain(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindPhaseView_ReadbackUncertain);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebTotpBindPhaseView.readbackUncertain()';
}


}




/// @nodoc


class WebTotpBindPhaseView_Completed extends WebTotpBindPhaseView {
  const WebTotpBindPhaseView_Completed({required this.entryId, required this.groupId, this.filled}): super._();
  

 final  String entryId;
 final  String groupId;
 final  bool? filled;

/// Create a copy of WebTotpBindPhaseView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebTotpBindPhaseView_CompletedCopyWith<WebTotpBindPhaseView_Completed> get copyWith => _$WebTotpBindPhaseView_CompletedCopyWithImpl<WebTotpBindPhaseView_Completed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindPhaseView_Completed&&(identical(other.entryId, entryId) || other.entryId == entryId)&&(identical(other.groupId, groupId) || other.groupId == groupId)&&(identical(other.filled, filled) || other.filled == filled));
}


@override
int get hashCode => Object.hash(runtimeType,entryId,groupId,filled);

@override
String toString() {
  return 'WebTotpBindPhaseView.completed(entryId: $entryId, groupId: $groupId, filled: $filled)';
}


}

/// @nodoc
abstract mixin class $WebTotpBindPhaseView_CompletedCopyWith<$Res> implements $WebTotpBindPhaseViewCopyWith<$Res> {
  factory $WebTotpBindPhaseView_CompletedCopyWith(WebTotpBindPhaseView_Completed value, $Res Function(WebTotpBindPhaseView_Completed) _then) = _$WebTotpBindPhaseView_CompletedCopyWithImpl;
@useResult
$Res call({
 String entryId, String groupId, bool? filled
});




}
/// @nodoc
class _$WebTotpBindPhaseView_CompletedCopyWithImpl<$Res>
    implements $WebTotpBindPhaseView_CompletedCopyWith<$Res> {
  _$WebTotpBindPhaseView_CompletedCopyWithImpl(this._self, this._then);

  final WebTotpBindPhaseView_Completed _self;
  final $Res Function(WebTotpBindPhaseView_Completed) _then;

/// Create a copy of WebTotpBindPhaseView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? entryId = null,Object? groupId = null,Object? filled = freezed,}) {
  return _then(WebTotpBindPhaseView_Completed(
entryId: null == entryId ? _self.entryId : entryId // ignore: cast_nullable_to_non_nullable
as String,groupId: null == groupId ? _self.groupId : groupId // ignore: cast_nullable_to_non_nullable
as String,filled: freezed == filled ? _self.filled : filled // ignore: cast_nullable_to_non_nullable
as bool?,
  ));
}


}

/// @nodoc


class WebTotpBindPhaseView_Failed extends WebTotpBindPhaseView {
  const WebTotpBindPhaseView_Failed({required this.error}): super._();
  

 final  WebTotpBindErrorView error;

/// Create a copy of WebTotpBindPhaseView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebTotpBindPhaseView_FailedCopyWith<WebTotpBindPhaseView_Failed> get copyWith => _$WebTotpBindPhaseView_FailedCopyWithImpl<WebTotpBindPhaseView_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindPhaseView_Failed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'WebTotpBindPhaseView.failed(error: $error)';
}


}

/// @nodoc
abstract mixin class $WebTotpBindPhaseView_FailedCopyWith<$Res> implements $WebTotpBindPhaseViewCopyWith<$Res> {
  factory $WebTotpBindPhaseView_FailedCopyWith(WebTotpBindPhaseView_Failed value, $Res Function(WebTotpBindPhaseView_Failed) _then) = _$WebTotpBindPhaseView_FailedCopyWithImpl;
@useResult
$Res call({
 WebTotpBindErrorView error
});




}
/// @nodoc
class _$WebTotpBindPhaseView_FailedCopyWithImpl<$Res>
    implements $WebTotpBindPhaseView_FailedCopyWith<$Res> {
  _$WebTotpBindPhaseView_FailedCopyWithImpl(this._self, this._then);

  final WebTotpBindPhaseView_Failed _self;
  final $Res Function(WebTotpBindPhaseView_Failed) _then;

/// Create a copy of WebTotpBindPhaseView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(WebTotpBindPhaseView_Failed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as WebTotpBindErrorView,
  ));
}


}

/// @nodoc
mixin _$WebTotpBindTargetInput {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindTargetInput);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebTotpBindTargetInput()';
}


}

/// @nodoc
class $WebTotpBindTargetInputCopyWith<$Res>  {
$WebTotpBindTargetInputCopyWith(WebTotpBindTargetInput _, $Res Function(WebTotpBindTargetInput) __);
}


/// Adds pattern-matching-related methods to [WebTotpBindTargetInput].
extension WebTotpBindTargetInputPatterns on WebTotpBindTargetInput {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( WebTotpBindTargetInput_Existing value)?  existing,TResult Function( WebTotpBindTargetInput_NewLogin value)?  newLogin,required TResult orElse(),}){
final _that = this;
switch (_that) {
case WebTotpBindTargetInput_Existing() when existing != null:
return existing(_that);case WebTotpBindTargetInput_NewLogin() when newLogin != null:
return newLogin(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( WebTotpBindTargetInput_Existing value)  existing,required TResult Function( WebTotpBindTargetInput_NewLogin value)  newLogin,}){
final _that = this;
switch (_that) {
case WebTotpBindTargetInput_Existing():
return existing(_that);case WebTotpBindTargetInput_NewLogin():
return newLogin(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( WebTotpBindTargetInput_Existing value)?  existing,TResult? Function( WebTotpBindTargetInput_NewLogin value)?  newLogin,}){
final _that = this;
switch (_that) {
case WebTotpBindTargetInput_Existing() when existing != null:
return existing(_that);case WebTotpBindTargetInput_NewLogin() when newLogin != null:
return newLogin(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String entryId)?  existing,TResult Function( String title,  String username,  String url)?  newLogin,required TResult orElse(),}) {final _that = this;
switch (_that) {
case WebTotpBindTargetInput_Existing() when existing != null:
return existing(_that.entryId);case WebTotpBindTargetInput_NewLogin() when newLogin != null:
return newLogin(_that.title,_that.username,_that.url);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String entryId)  existing,required TResult Function( String title,  String username,  String url)  newLogin,}) {final _that = this;
switch (_that) {
case WebTotpBindTargetInput_Existing():
return existing(_that.entryId);case WebTotpBindTargetInput_NewLogin():
return newLogin(_that.title,_that.username,_that.url);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String entryId)?  existing,TResult? Function( String title,  String username,  String url)?  newLogin,}) {final _that = this;
switch (_that) {
case WebTotpBindTargetInput_Existing() when existing != null:
return existing(_that.entryId);case WebTotpBindTargetInput_NewLogin() when newLogin != null:
return newLogin(_that.title,_that.username,_that.url);case _:
  return null;

}
}

}

/// @nodoc


class WebTotpBindTargetInput_Existing extends WebTotpBindTargetInput {
  const WebTotpBindTargetInput_Existing({required this.entryId}): super._();
  

 final  String entryId;

/// Create a copy of WebTotpBindTargetInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebTotpBindTargetInput_ExistingCopyWith<WebTotpBindTargetInput_Existing> get copyWith => _$WebTotpBindTargetInput_ExistingCopyWithImpl<WebTotpBindTargetInput_Existing>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindTargetInput_Existing&&(identical(other.entryId, entryId) || other.entryId == entryId));
}


@override
int get hashCode => Object.hash(runtimeType,entryId);

@override
String toString() {
  return 'WebTotpBindTargetInput.existing(entryId: $entryId)';
}


}

/// @nodoc
abstract mixin class $WebTotpBindTargetInput_ExistingCopyWith<$Res> implements $WebTotpBindTargetInputCopyWith<$Res> {
  factory $WebTotpBindTargetInput_ExistingCopyWith(WebTotpBindTargetInput_Existing value, $Res Function(WebTotpBindTargetInput_Existing) _then) = _$WebTotpBindTargetInput_ExistingCopyWithImpl;
@useResult
$Res call({
 String entryId
});




}
/// @nodoc
class _$WebTotpBindTargetInput_ExistingCopyWithImpl<$Res>
    implements $WebTotpBindTargetInput_ExistingCopyWith<$Res> {
  _$WebTotpBindTargetInput_ExistingCopyWithImpl(this._self, this._then);

  final WebTotpBindTargetInput_Existing _self;
  final $Res Function(WebTotpBindTargetInput_Existing) _then;

/// Create a copy of WebTotpBindTargetInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? entryId = null,}) {
  return _then(WebTotpBindTargetInput_Existing(
entryId: null == entryId ? _self.entryId : entryId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class WebTotpBindTargetInput_NewLogin extends WebTotpBindTargetInput {
  const WebTotpBindTargetInput_NewLogin({required this.title, required this.username, required this.url}): super._();
  

 final  String title;
 final  String username;
 final  String url;

/// Create a copy of WebTotpBindTargetInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebTotpBindTargetInput_NewLoginCopyWith<WebTotpBindTargetInput_NewLogin> get copyWith => _$WebTotpBindTargetInput_NewLoginCopyWithImpl<WebTotpBindTargetInput_NewLogin>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebTotpBindTargetInput_NewLogin&&(identical(other.title, title) || other.title == title)&&(identical(other.username, username) || other.username == username)&&(identical(other.url, url) || other.url == url));
}


@override
int get hashCode => Object.hash(runtimeType,title,username,url);

@override
String toString() {
  return 'WebTotpBindTargetInput.newLogin(title: $title, username: $username, url: $url)';
}


}

/// @nodoc
abstract mixin class $WebTotpBindTargetInput_NewLoginCopyWith<$Res> implements $WebTotpBindTargetInputCopyWith<$Res> {
  factory $WebTotpBindTargetInput_NewLoginCopyWith(WebTotpBindTargetInput_NewLogin value, $Res Function(WebTotpBindTargetInput_NewLogin) _then) = _$WebTotpBindTargetInput_NewLoginCopyWithImpl;
@useResult
$Res call({
 String title, String username, String url
});




}
/// @nodoc
class _$WebTotpBindTargetInput_NewLoginCopyWithImpl<$Res>
    implements $WebTotpBindTargetInput_NewLoginCopyWith<$Res> {
  _$WebTotpBindTargetInput_NewLoginCopyWithImpl(this._self, this._then);

  final WebTotpBindTargetInput_NewLogin _self;
  final $Res Function(WebTotpBindTargetInput_NewLogin) _then;

/// Create a copy of WebTotpBindTargetInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? title = null,Object? username = null,Object? url = null,}) {
  return _then(WebTotpBindTargetInput_NewLogin(
title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,username: null == username ? _self.username : username // ignore: cast_nullable_to_non_nullable
as String,url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
