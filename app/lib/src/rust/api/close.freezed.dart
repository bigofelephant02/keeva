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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( CommandResultView result)?  allow,TResult Function()?  cancel,TResult Function( bool canSave)?  confirm,TResult Function( CommandResultView result)?  startSave,TResult Function()?  waitForSave,required TResult orElse(),}) {final _that = this;
switch (_that) {
case CloseReplyView_Allow() when allow != null:
return allow(_that.result);case CloseReplyView_Cancel() when cancel != null:
return cancel();case CloseReplyView_Confirm() when confirm != null:
return confirm(_that.canSave);case CloseReplyView_StartSave() when startSave != null:
return startSave(_that.result);case CloseReplyView_WaitForSave() when waitForSave != null:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( CommandResultView result)  allow,required TResult Function()  cancel,required TResult Function( bool canSave)  confirm,required TResult Function( CommandResultView result)  startSave,required TResult Function()  waitForSave,}) {final _that = this;
switch (_that) {
case CloseReplyView_Allow():
return allow(_that.result);case CloseReplyView_Cancel():
return cancel();case CloseReplyView_Confirm():
return confirm(_that.canSave);case CloseReplyView_StartSave():
return startSave(_that.result);case CloseReplyView_WaitForSave():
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( CommandResultView result)?  allow,TResult? Function()?  cancel,TResult? Function( bool canSave)?  confirm,TResult? Function( CommandResultView result)?  startSave,TResult? Function()?  waitForSave,}) {final _that = this;
switch (_that) {
case CloseReplyView_Allow() when allow != null:
return allow(_that.result);case CloseReplyView_Cancel() when cancel != null:
return cancel();case CloseReplyView_Confirm() when confirm != null:
return confirm(_that.canSave);case CloseReplyView_StartSave() when startSave != null:
return startSave(_that.result);case CloseReplyView_WaitForSave() when waitForSave != null:
return waitForSave();case _:
  return null;

}
}

}

/// @nodoc


class CloseReplyView_Allow extends CloseReplyView {
  const CloseReplyView_Allow({required this.result}): super._();
  

 final  CommandResultView result;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseReplyView_AllowCopyWith<CloseReplyView_Allow> get copyWith => _$CloseReplyView_AllowCopyWithImpl<CloseReplyView_Allow>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView_Allow&&(identical(other.result, result) || other.result == result));
}


@override
int get hashCode => Object.hash(runtimeType,result);

@override
String toString() {
  return 'CloseReplyView.allow(result: $result)';
}


}

/// @nodoc
abstract mixin class $CloseReplyView_AllowCopyWith<$Res> implements $CloseReplyViewCopyWith<$Res> {
  factory $CloseReplyView_AllowCopyWith(CloseReplyView_Allow value, $Res Function(CloseReplyView_Allow) _then) = _$CloseReplyView_AllowCopyWithImpl;
@useResult
$Res call({
 CommandResultView result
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
@pragma('vm:prefer-inline') $Res call({Object? result = null,}) {
  return _then(CloseReplyView_Allow(
result: null == result ? _self.result : result // ignore: cast_nullable_to_non_nullable
as CommandResultView,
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
  const CloseReplyView_StartSave({required this.result}): super._();
  

 final  CommandResultView result;

/// Create a copy of CloseReplyView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CloseReplyView_StartSaveCopyWith<CloseReplyView_StartSave> get copyWith => _$CloseReplyView_StartSaveCopyWithImpl<CloseReplyView_StartSave>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CloseReplyView_StartSave&&(identical(other.result, result) || other.result == result));
}


@override
int get hashCode => Object.hash(runtimeType,result);

@override
String toString() {
  return 'CloseReplyView.startSave(result: $result)';
}


}

/// @nodoc
abstract mixin class $CloseReplyView_StartSaveCopyWith<$Res> implements $CloseReplyViewCopyWith<$Res> {
  factory $CloseReplyView_StartSaveCopyWith(CloseReplyView_StartSave value, $Res Function(CloseReplyView_StartSave) _then) = _$CloseReplyView_StartSaveCopyWithImpl;
@useResult
$Res call({
 CommandResultView result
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
@pragma('vm:prefer-inline') $Res call({Object? result = null,}) {
  return _then(CloseReplyView_StartSave(
result: null == result ? _self.result : result // ignore: cast_nullable_to_non_nullable
as CommandResultView,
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
