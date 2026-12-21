// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'passkey.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$PasskeyAssertQueryResultView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PasskeyAssertQueryResultView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PasskeyAssertQueryResultView()';
}


}

/// @nodoc
class $PasskeyAssertQueryResultViewCopyWith<$Res>  {
$PasskeyAssertQueryResultViewCopyWith(PasskeyAssertQueryResultView _, $Res Function(PasskeyAssertQueryResultView) __);
}


/// Adds pattern-matching-related methods to [PasskeyAssertQueryResultView].
extension PasskeyAssertQueryResultViewPatterns on PasskeyAssertQueryResultView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( PasskeyAssertQueryResultView_Locked value)?  locked,TResult Function( PasskeyAssertQueryResultView_Error value)?  error,TResult Function( PasskeyAssertQueryResultView_Candidates value)?  candidates,required TResult orElse(),}){
final _that = this;
switch (_that) {
case PasskeyAssertQueryResultView_Locked() when locked != null:
return locked(_that);case PasskeyAssertQueryResultView_Error() when error != null:
return error(_that);case PasskeyAssertQueryResultView_Candidates() when candidates != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( PasskeyAssertQueryResultView_Locked value)  locked,required TResult Function( PasskeyAssertQueryResultView_Error value)  error,required TResult Function( PasskeyAssertQueryResultView_Candidates value)  candidates,}){
final _that = this;
switch (_that) {
case PasskeyAssertQueryResultView_Locked():
return locked(_that);case PasskeyAssertQueryResultView_Error():
return error(_that);case PasskeyAssertQueryResultView_Candidates():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( PasskeyAssertQueryResultView_Locked value)?  locked,TResult? Function( PasskeyAssertQueryResultView_Error value)?  error,TResult? Function( PasskeyAssertQueryResultView_Candidates value)?  candidates,}){
final _that = this;
switch (_that) {
case PasskeyAssertQueryResultView_Locked() when locked != null:
return locked(_that);case PasskeyAssertQueryResultView_Error() when error != null:
return error(_that);case PasskeyAssertQueryResultView_Candidates() when candidates != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( bool hasTargetVault)?  locked,TResult Function( PasskeySessionErrorView error)?  error,TResult Function( String rpId,  String originLabel,  String? appId,  bool originVerifiedByBrowser,  List<PasskeyAssertCandidateView> items)?  candidates,required TResult orElse(),}) {final _that = this;
switch (_that) {
case PasskeyAssertQueryResultView_Locked() when locked != null:
return locked(_that.hasTargetVault);case PasskeyAssertQueryResultView_Error() when error != null:
return error(_that.error);case PasskeyAssertQueryResultView_Candidates() when candidates != null:
return candidates(_that.rpId,_that.originLabel,_that.appId,_that.originVerifiedByBrowser,_that.items);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( bool hasTargetVault)  locked,required TResult Function( PasskeySessionErrorView error)  error,required TResult Function( String rpId,  String originLabel,  String? appId,  bool originVerifiedByBrowser,  List<PasskeyAssertCandidateView> items)  candidates,}) {final _that = this;
switch (_that) {
case PasskeyAssertQueryResultView_Locked():
return locked(_that.hasTargetVault);case PasskeyAssertQueryResultView_Error():
return error(_that.error);case PasskeyAssertQueryResultView_Candidates():
return candidates(_that.rpId,_that.originLabel,_that.appId,_that.originVerifiedByBrowser,_that.items);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( bool hasTargetVault)?  locked,TResult? Function( PasskeySessionErrorView error)?  error,TResult? Function( String rpId,  String originLabel,  String? appId,  bool originVerifiedByBrowser,  List<PasskeyAssertCandidateView> items)?  candidates,}) {final _that = this;
switch (_that) {
case PasskeyAssertQueryResultView_Locked() when locked != null:
return locked(_that.hasTargetVault);case PasskeyAssertQueryResultView_Error() when error != null:
return error(_that.error);case PasskeyAssertQueryResultView_Candidates() when candidates != null:
return candidates(_that.rpId,_that.originLabel,_that.appId,_that.originVerifiedByBrowser,_that.items);case _:
  return null;

}
}

}

/// @nodoc


class PasskeyAssertQueryResultView_Locked extends PasskeyAssertQueryResultView {
  const PasskeyAssertQueryResultView_Locked({required this.hasTargetVault}): super._();
  

 final  bool hasTargetVault;

/// Create a copy of PasskeyAssertQueryResultView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PasskeyAssertQueryResultView_LockedCopyWith<PasskeyAssertQueryResultView_Locked> get copyWith => _$PasskeyAssertQueryResultView_LockedCopyWithImpl<PasskeyAssertQueryResultView_Locked>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PasskeyAssertQueryResultView_Locked&&(identical(other.hasTargetVault, hasTargetVault) || other.hasTargetVault == hasTargetVault));
}


@override
int get hashCode => Object.hash(runtimeType,hasTargetVault);

@override
String toString() {
  return 'PasskeyAssertQueryResultView.locked(hasTargetVault: $hasTargetVault)';
}


}

/// @nodoc
abstract mixin class $PasskeyAssertQueryResultView_LockedCopyWith<$Res> implements $PasskeyAssertQueryResultViewCopyWith<$Res> {
  factory $PasskeyAssertQueryResultView_LockedCopyWith(PasskeyAssertQueryResultView_Locked value, $Res Function(PasskeyAssertQueryResultView_Locked) _then) = _$PasskeyAssertQueryResultView_LockedCopyWithImpl;
@useResult
$Res call({
 bool hasTargetVault
});




}
/// @nodoc
class _$PasskeyAssertQueryResultView_LockedCopyWithImpl<$Res>
    implements $PasskeyAssertQueryResultView_LockedCopyWith<$Res> {
  _$PasskeyAssertQueryResultView_LockedCopyWithImpl(this._self, this._then);

  final PasskeyAssertQueryResultView_Locked _self;
  final $Res Function(PasskeyAssertQueryResultView_Locked) _then;

/// Create a copy of PasskeyAssertQueryResultView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? hasTargetVault = null,}) {
  return _then(PasskeyAssertQueryResultView_Locked(
hasTargetVault: null == hasTargetVault ? _self.hasTargetVault : hasTargetVault // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class PasskeyAssertQueryResultView_Error extends PasskeyAssertQueryResultView {
  const PasskeyAssertQueryResultView_Error({required this.error}): super._();
  

 final  PasskeySessionErrorView error;

/// Create a copy of PasskeyAssertQueryResultView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PasskeyAssertQueryResultView_ErrorCopyWith<PasskeyAssertQueryResultView_Error> get copyWith => _$PasskeyAssertQueryResultView_ErrorCopyWithImpl<PasskeyAssertQueryResultView_Error>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PasskeyAssertQueryResultView_Error&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'PasskeyAssertQueryResultView.error(error: $error)';
}


}

/// @nodoc
abstract mixin class $PasskeyAssertQueryResultView_ErrorCopyWith<$Res> implements $PasskeyAssertQueryResultViewCopyWith<$Res> {
  factory $PasskeyAssertQueryResultView_ErrorCopyWith(PasskeyAssertQueryResultView_Error value, $Res Function(PasskeyAssertQueryResultView_Error) _then) = _$PasskeyAssertQueryResultView_ErrorCopyWithImpl;
@useResult
$Res call({
 PasskeySessionErrorView error
});




}
/// @nodoc
class _$PasskeyAssertQueryResultView_ErrorCopyWithImpl<$Res>
    implements $PasskeyAssertQueryResultView_ErrorCopyWith<$Res> {
  _$PasskeyAssertQueryResultView_ErrorCopyWithImpl(this._self, this._then);

  final PasskeyAssertQueryResultView_Error _self;
  final $Res Function(PasskeyAssertQueryResultView_Error) _then;

/// Create a copy of PasskeyAssertQueryResultView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(PasskeyAssertQueryResultView_Error(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as PasskeySessionErrorView,
  ));
}


}

/// @nodoc


class PasskeyAssertQueryResultView_Candidates extends PasskeyAssertQueryResultView {
  const PasskeyAssertQueryResultView_Candidates({required this.rpId, required this.originLabel, this.appId, required this.originVerifiedByBrowser, required  List<PasskeyAssertCandidateView> items}): _items = items,super._();
  

 final  String rpId;
 final  String originLabel;
 final  String? appId;
 final  bool originVerifiedByBrowser;
 final  List<PasskeyAssertCandidateView> _items;
 List<PasskeyAssertCandidateView> get items {
  if (_items is EqualUnmodifiableListView) return _items;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_items);
}


/// Create a copy of PasskeyAssertQueryResultView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PasskeyAssertQueryResultView_CandidatesCopyWith<PasskeyAssertQueryResultView_Candidates> get copyWith => _$PasskeyAssertQueryResultView_CandidatesCopyWithImpl<PasskeyAssertQueryResultView_Candidates>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PasskeyAssertQueryResultView_Candidates&&(identical(other.rpId, rpId) || other.rpId == rpId)&&(identical(other.originLabel, originLabel) || other.originLabel == originLabel)&&(identical(other.appId, appId) || other.appId == appId)&&(identical(other.originVerifiedByBrowser, originVerifiedByBrowser) || other.originVerifiedByBrowser == originVerifiedByBrowser)&&const DeepCollectionEquality().equals(other._items, _items));
}


@override
int get hashCode => Object.hash(runtimeType,rpId,originLabel,appId,originVerifiedByBrowser,const DeepCollectionEquality().hash(_items));

@override
String toString() {
  return 'PasskeyAssertQueryResultView.candidates(rpId: $rpId, originLabel: $originLabel, appId: $appId, originVerifiedByBrowser: $originVerifiedByBrowser, items: $items)';
}


}

/// @nodoc
abstract mixin class $PasskeyAssertQueryResultView_CandidatesCopyWith<$Res> implements $PasskeyAssertQueryResultViewCopyWith<$Res> {
  factory $PasskeyAssertQueryResultView_CandidatesCopyWith(PasskeyAssertQueryResultView_Candidates value, $Res Function(PasskeyAssertQueryResultView_Candidates) _then) = _$PasskeyAssertQueryResultView_CandidatesCopyWithImpl;
@useResult
$Res call({
 String rpId, String originLabel, String? appId, bool originVerifiedByBrowser, List<PasskeyAssertCandidateView> items
});




}
/// @nodoc
class _$PasskeyAssertQueryResultView_CandidatesCopyWithImpl<$Res>
    implements $PasskeyAssertQueryResultView_CandidatesCopyWith<$Res> {
  _$PasskeyAssertQueryResultView_CandidatesCopyWithImpl(this._self, this._then);

  final PasskeyAssertQueryResultView_Candidates _self;
  final $Res Function(PasskeyAssertQueryResultView_Candidates) _then;

/// Create a copy of PasskeyAssertQueryResultView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? rpId = null,Object? originLabel = null,Object? appId = freezed,Object? originVerifiedByBrowser = null,Object? items = null,}) {
  return _then(PasskeyAssertQueryResultView_Candidates(
rpId: null == rpId ? _self.rpId : rpId // ignore: cast_nullable_to_non_nullable
as String,originLabel: null == originLabel ? _self.originLabel : originLabel // ignore: cast_nullable_to_non_nullable
as String,appId: freezed == appId ? _self.appId : appId // ignore: cast_nullable_to_non_nullable
as String?,originVerifiedByBrowser: null == originVerifiedByBrowser ? _self.originVerifiedByBrowser : originVerifiedByBrowser // ignore: cast_nullable_to_non_nullable
as bool,items: null == items ? _self._items : items // ignore: cast_nullable_to_non_nullable
as List<PasskeyAssertCandidateView>,
  ));
}


}

/// @nodoc
mixin _$PasskeyCreateTargetInput {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PasskeyCreateTargetInput);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PasskeyCreateTargetInput()';
}


}

/// @nodoc
class $PasskeyCreateTargetInputCopyWith<$Res>  {
$PasskeyCreateTargetInputCopyWith(PasskeyCreateTargetInput _, $Res Function(PasskeyCreateTargetInput) __);
}


/// Adds pattern-matching-related methods to [PasskeyCreateTargetInput].
extension PasskeyCreateTargetInputPatterns on PasskeyCreateTargetInput {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( PasskeyCreateTargetInput_Existing value)?  existing,TResult Function( PasskeyCreateTargetInput_NewLogin value)?  newLogin,required TResult orElse(),}){
final _that = this;
switch (_that) {
case PasskeyCreateTargetInput_Existing() when existing != null:
return existing(_that);case PasskeyCreateTargetInput_NewLogin() when newLogin != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( PasskeyCreateTargetInput_Existing value)  existing,required TResult Function( PasskeyCreateTargetInput_NewLogin value)  newLogin,}){
final _that = this;
switch (_that) {
case PasskeyCreateTargetInput_Existing():
return existing(_that);case PasskeyCreateTargetInput_NewLogin():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( PasskeyCreateTargetInput_Existing value)?  existing,TResult? Function( PasskeyCreateTargetInput_NewLogin value)?  newLogin,}){
final _that = this;
switch (_that) {
case PasskeyCreateTargetInput_Existing() when existing != null:
return existing(_that);case PasskeyCreateTargetInput_NewLogin() when newLogin != null:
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
case PasskeyCreateTargetInput_Existing() when existing != null:
return existing(_that.entryId);case PasskeyCreateTargetInput_NewLogin() when newLogin != null:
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
case PasskeyCreateTargetInput_Existing():
return existing(_that.entryId);case PasskeyCreateTargetInput_NewLogin():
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
case PasskeyCreateTargetInput_Existing() when existing != null:
return existing(_that.entryId);case PasskeyCreateTargetInput_NewLogin() when newLogin != null:
return newLogin(_that.title,_that.username,_that.url);case _:
  return null;

}
}

}

/// @nodoc


class PasskeyCreateTargetInput_Existing extends PasskeyCreateTargetInput {
  const PasskeyCreateTargetInput_Existing({required this.entryId}): super._();
  

 final  String entryId;

/// Create a copy of PasskeyCreateTargetInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PasskeyCreateTargetInput_ExistingCopyWith<PasskeyCreateTargetInput_Existing> get copyWith => _$PasskeyCreateTargetInput_ExistingCopyWithImpl<PasskeyCreateTargetInput_Existing>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PasskeyCreateTargetInput_Existing&&(identical(other.entryId, entryId) || other.entryId == entryId));
}


@override
int get hashCode => Object.hash(runtimeType,entryId);

@override
String toString() {
  return 'PasskeyCreateTargetInput.existing(entryId: $entryId)';
}


}

/// @nodoc
abstract mixin class $PasskeyCreateTargetInput_ExistingCopyWith<$Res> implements $PasskeyCreateTargetInputCopyWith<$Res> {
  factory $PasskeyCreateTargetInput_ExistingCopyWith(PasskeyCreateTargetInput_Existing value, $Res Function(PasskeyCreateTargetInput_Existing) _then) = _$PasskeyCreateTargetInput_ExistingCopyWithImpl;
@useResult
$Res call({
 String entryId
});




}
/// @nodoc
class _$PasskeyCreateTargetInput_ExistingCopyWithImpl<$Res>
    implements $PasskeyCreateTargetInput_ExistingCopyWith<$Res> {
  _$PasskeyCreateTargetInput_ExistingCopyWithImpl(this._self, this._then);

  final PasskeyCreateTargetInput_Existing _self;
  final $Res Function(PasskeyCreateTargetInput_Existing) _then;

/// Create a copy of PasskeyCreateTargetInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? entryId = null,}) {
  return _then(PasskeyCreateTargetInput_Existing(
entryId: null == entryId ? _self.entryId : entryId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class PasskeyCreateTargetInput_NewLogin extends PasskeyCreateTargetInput {
  const PasskeyCreateTargetInput_NewLogin({required this.title, required this.username, required this.url}): super._();
  

 final  String title;
 final  String username;
 final  String url;

/// Create a copy of PasskeyCreateTargetInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PasskeyCreateTargetInput_NewLoginCopyWith<PasskeyCreateTargetInput_NewLogin> get copyWith => _$PasskeyCreateTargetInput_NewLoginCopyWithImpl<PasskeyCreateTargetInput_NewLogin>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PasskeyCreateTargetInput_NewLogin&&(identical(other.title, title) || other.title == title)&&(identical(other.username, username) || other.username == username)&&(identical(other.url, url) || other.url == url));
}


@override
int get hashCode => Object.hash(runtimeType,title,username,url);

@override
String toString() {
  return 'PasskeyCreateTargetInput.newLogin(title: $title, username: $username, url: $url)';
}


}

/// @nodoc
abstract mixin class $PasskeyCreateTargetInput_NewLoginCopyWith<$Res> implements $PasskeyCreateTargetInputCopyWith<$Res> {
  factory $PasskeyCreateTargetInput_NewLoginCopyWith(PasskeyCreateTargetInput_NewLogin value, $Res Function(PasskeyCreateTargetInput_NewLogin) _then) = _$PasskeyCreateTargetInput_NewLoginCopyWithImpl;
@useResult
$Res call({
 String title, String username, String url
});




}
/// @nodoc
class _$PasskeyCreateTargetInput_NewLoginCopyWithImpl<$Res>
    implements $PasskeyCreateTargetInput_NewLoginCopyWith<$Res> {
  _$PasskeyCreateTargetInput_NewLoginCopyWithImpl(this._self, this._then);

  final PasskeyCreateTargetInput_NewLogin _self;
  final $Res Function(PasskeyCreateTargetInput_NewLogin) _then;

/// Create a copy of PasskeyCreateTargetInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? title = null,Object? username = null,Object? url = null,}) {
  return _then(PasskeyCreateTargetInput_NewLogin(
title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,username: null == username ? _self.username : username // ignore: cast_nullable_to_non_nullable
as String,url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$WebPasskeyCreatePhaseView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebPasskeyCreatePhaseView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebPasskeyCreatePhaseView()';
}


}

/// @nodoc
class $WebPasskeyCreatePhaseViewCopyWith<$Res>  {
$WebPasskeyCreatePhaseViewCopyWith(WebPasskeyCreatePhaseView _, $Res Function(WebPasskeyCreatePhaseView) __);
}


/// Adds pattern-matching-related methods to [WebPasskeyCreatePhaseView].
extension WebPasskeyCreatePhaseViewPatterns on WebPasskeyCreatePhaseView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( WebPasskeyCreatePhaseView_PendingConfirm value)?  pendingConfirm,TResult Function( WebPasskeyCreatePhaseView_Saving value)?  saving,TResult Function( WebPasskeyCreatePhaseView_ReadbackUncertain value)?  readbackUncertain,TResult Function( WebPasskeyCreatePhaseView_Completed value)?  completed,TResult Function( WebPasskeyCreatePhaseView_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case WebPasskeyCreatePhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm(_that);case WebPasskeyCreatePhaseView_Saving() when saving != null:
return saving(_that);case WebPasskeyCreatePhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain(_that);case WebPasskeyCreatePhaseView_Completed() when completed != null:
return completed(_that);case WebPasskeyCreatePhaseView_Failed() when failed != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( WebPasskeyCreatePhaseView_PendingConfirm value)  pendingConfirm,required TResult Function( WebPasskeyCreatePhaseView_Saving value)  saving,required TResult Function( WebPasskeyCreatePhaseView_ReadbackUncertain value)  readbackUncertain,required TResult Function( WebPasskeyCreatePhaseView_Completed value)  completed,required TResult Function( WebPasskeyCreatePhaseView_Failed value)  failed,}){
final _that = this;
switch (_that) {
case WebPasskeyCreatePhaseView_PendingConfirm():
return pendingConfirm(_that);case WebPasskeyCreatePhaseView_Saving():
return saving(_that);case WebPasskeyCreatePhaseView_ReadbackUncertain():
return readbackUncertain(_that);case WebPasskeyCreatePhaseView_Completed():
return completed(_that);case WebPasskeyCreatePhaseView_Failed():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( WebPasskeyCreatePhaseView_PendingConfirm value)?  pendingConfirm,TResult? Function( WebPasskeyCreatePhaseView_Saving value)?  saving,TResult? Function( WebPasskeyCreatePhaseView_ReadbackUncertain value)?  readbackUncertain,TResult? Function( WebPasskeyCreatePhaseView_Completed value)?  completed,TResult? Function( WebPasskeyCreatePhaseView_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case WebPasskeyCreatePhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm(_that);case WebPasskeyCreatePhaseView_Saving() when saving != null:
return saving(_that);case WebPasskeyCreatePhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain(_that);case WebPasskeyCreatePhaseView_Completed() when completed != null:
return completed(_that);case WebPasskeyCreatePhaseView_Failed() when failed != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  pendingConfirm,TResult Function()?  saving,TResult Function()?  readbackUncertain,TResult Function( String entryId,  String groupId)?  completed,TResult Function( PasskeySessionErrorView error)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case WebPasskeyCreatePhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm();case WebPasskeyCreatePhaseView_Saving() when saving != null:
return saving();case WebPasskeyCreatePhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain();case WebPasskeyCreatePhaseView_Completed() when completed != null:
return completed(_that.entryId,_that.groupId);case WebPasskeyCreatePhaseView_Failed() when failed != null:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  pendingConfirm,required TResult Function()  saving,required TResult Function()  readbackUncertain,required TResult Function( String entryId,  String groupId)  completed,required TResult Function( PasskeySessionErrorView error)  failed,}) {final _that = this;
switch (_that) {
case WebPasskeyCreatePhaseView_PendingConfirm():
return pendingConfirm();case WebPasskeyCreatePhaseView_Saving():
return saving();case WebPasskeyCreatePhaseView_ReadbackUncertain():
return readbackUncertain();case WebPasskeyCreatePhaseView_Completed():
return completed(_that.entryId,_that.groupId);case WebPasskeyCreatePhaseView_Failed():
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  pendingConfirm,TResult? Function()?  saving,TResult? Function()?  readbackUncertain,TResult? Function( String entryId,  String groupId)?  completed,TResult? Function( PasskeySessionErrorView error)?  failed,}) {final _that = this;
switch (_that) {
case WebPasskeyCreatePhaseView_PendingConfirm() when pendingConfirm != null:
return pendingConfirm();case WebPasskeyCreatePhaseView_Saving() when saving != null:
return saving();case WebPasskeyCreatePhaseView_ReadbackUncertain() when readbackUncertain != null:
return readbackUncertain();case WebPasskeyCreatePhaseView_Completed() when completed != null:
return completed(_that.entryId,_that.groupId);case WebPasskeyCreatePhaseView_Failed() when failed != null:
return failed(_that.error);case _:
  return null;

}
}

}

/// @nodoc


class WebPasskeyCreatePhaseView_PendingConfirm extends WebPasskeyCreatePhaseView {
  const WebPasskeyCreatePhaseView_PendingConfirm(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebPasskeyCreatePhaseView_PendingConfirm);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebPasskeyCreatePhaseView.pendingConfirm()';
}


}




/// @nodoc


class WebPasskeyCreatePhaseView_Saving extends WebPasskeyCreatePhaseView {
  const WebPasskeyCreatePhaseView_Saving(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebPasskeyCreatePhaseView_Saving);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebPasskeyCreatePhaseView.saving()';
}


}




/// @nodoc


class WebPasskeyCreatePhaseView_ReadbackUncertain extends WebPasskeyCreatePhaseView {
  const WebPasskeyCreatePhaseView_ReadbackUncertain(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebPasskeyCreatePhaseView_ReadbackUncertain);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WebPasskeyCreatePhaseView.readbackUncertain()';
}


}




/// @nodoc


class WebPasskeyCreatePhaseView_Completed extends WebPasskeyCreatePhaseView {
  const WebPasskeyCreatePhaseView_Completed({required this.entryId, required this.groupId}): super._();
  

 final  String entryId;
 final  String groupId;

/// Create a copy of WebPasskeyCreatePhaseView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebPasskeyCreatePhaseView_CompletedCopyWith<WebPasskeyCreatePhaseView_Completed> get copyWith => _$WebPasskeyCreatePhaseView_CompletedCopyWithImpl<WebPasskeyCreatePhaseView_Completed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebPasskeyCreatePhaseView_Completed&&(identical(other.entryId, entryId) || other.entryId == entryId)&&(identical(other.groupId, groupId) || other.groupId == groupId));
}


@override
int get hashCode => Object.hash(runtimeType,entryId,groupId);

@override
String toString() {
  return 'WebPasskeyCreatePhaseView.completed(entryId: $entryId, groupId: $groupId)';
}


}

/// @nodoc
abstract mixin class $WebPasskeyCreatePhaseView_CompletedCopyWith<$Res> implements $WebPasskeyCreatePhaseViewCopyWith<$Res> {
  factory $WebPasskeyCreatePhaseView_CompletedCopyWith(WebPasskeyCreatePhaseView_Completed value, $Res Function(WebPasskeyCreatePhaseView_Completed) _then) = _$WebPasskeyCreatePhaseView_CompletedCopyWithImpl;
@useResult
$Res call({
 String entryId, String groupId
});




}
/// @nodoc
class _$WebPasskeyCreatePhaseView_CompletedCopyWithImpl<$Res>
    implements $WebPasskeyCreatePhaseView_CompletedCopyWith<$Res> {
  _$WebPasskeyCreatePhaseView_CompletedCopyWithImpl(this._self, this._then);

  final WebPasskeyCreatePhaseView_Completed _self;
  final $Res Function(WebPasskeyCreatePhaseView_Completed) _then;

/// Create a copy of WebPasskeyCreatePhaseView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? entryId = null,Object? groupId = null,}) {
  return _then(WebPasskeyCreatePhaseView_Completed(
entryId: null == entryId ? _self.entryId : entryId // ignore: cast_nullable_to_non_nullable
as String,groupId: null == groupId ? _self.groupId : groupId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class WebPasskeyCreatePhaseView_Failed extends WebPasskeyCreatePhaseView {
  const WebPasskeyCreatePhaseView_Failed({required this.error}): super._();
  

 final  PasskeySessionErrorView error;

/// Create a copy of WebPasskeyCreatePhaseView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebPasskeyCreatePhaseView_FailedCopyWith<WebPasskeyCreatePhaseView_Failed> get copyWith => _$WebPasskeyCreatePhaseView_FailedCopyWithImpl<WebPasskeyCreatePhaseView_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebPasskeyCreatePhaseView_Failed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'WebPasskeyCreatePhaseView.failed(error: $error)';
}


}

/// @nodoc
abstract mixin class $WebPasskeyCreatePhaseView_FailedCopyWith<$Res> implements $WebPasskeyCreatePhaseViewCopyWith<$Res> {
  factory $WebPasskeyCreatePhaseView_FailedCopyWith(WebPasskeyCreatePhaseView_Failed value, $Res Function(WebPasskeyCreatePhaseView_Failed) _then) = _$WebPasskeyCreatePhaseView_FailedCopyWithImpl;
@useResult
$Res call({
 PasskeySessionErrorView error
});




}
/// @nodoc
class _$WebPasskeyCreatePhaseView_FailedCopyWithImpl<$Res>
    implements $WebPasskeyCreatePhaseView_FailedCopyWith<$Res> {
  _$WebPasskeyCreatePhaseView_FailedCopyWithImpl(this._self, this._then);

  final WebPasskeyCreatePhaseView_Failed _self;
  final $Res Function(WebPasskeyCreatePhaseView_Failed) _then;

/// Create a copy of WebPasskeyCreatePhaseView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(WebPasskeyCreatePhaseView_Failed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as PasskeySessionErrorView,
  ));
}


}

// dart format on
