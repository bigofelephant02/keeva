// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'access.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$DropContextView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DropContextView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DropContextView()';
}


}

/// @nodoc
class $DropContextViewCopyWith<$Res>  {
$DropContextViewCopyWith(DropContextView _, $Res Function(DropContextView) __);
}


/// Adds pattern-matching-related methods to [DropContextView].
extension DropContextViewPatterns on DropContextView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( DropContextView_Access value)?  access,TResult Function( DropContextView_TotpSetup value)?  totpSetup,required TResult orElse(),}){
final _that = this;
switch (_that) {
case DropContextView_Access() when access != null:
return access(_that);case DropContextView_TotpSetup() when totpSetup != null:
return totpSetup(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( DropContextView_Access value)  access,required TResult Function( DropContextView_TotpSetup value)  totpSetup,}){
final _that = this;
switch (_that) {
case DropContextView_Access():
return access(_that);case DropContextView_TotpSetup():
return totpSetup(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( DropContextView_Access value)?  access,TResult? Function( DropContextView_TotpSetup value)?  totpSetup,}){
final _that = this;
switch (_that) {
case DropContextView_Access() when access != null:
return access(_that);case DropContextView_TotpSetup() when totpSetup != null:
return totpSetup(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  access,TResult Function( String session,  String revision)?  totpSetup,required TResult orElse(),}) {final _that = this;
switch (_that) {
case DropContextView_Access() when access != null:
return access();case DropContextView_TotpSetup() when totpSetup != null:
return totpSetup(_that.session,_that.revision);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  access,required TResult Function( String session,  String revision)  totpSetup,}) {final _that = this;
switch (_that) {
case DropContextView_Access():
return access();case DropContextView_TotpSetup():
return totpSetup(_that.session,_that.revision);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  access,TResult? Function( String session,  String revision)?  totpSetup,}) {final _that = this;
switch (_that) {
case DropContextView_Access() when access != null:
return access();case DropContextView_TotpSetup() when totpSetup != null:
return totpSetup(_that.session,_that.revision);case _:
  return null;

}
}

}

/// @nodoc


class DropContextView_Access extends DropContextView {
  const DropContextView_Access(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DropContextView_Access);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DropContextView.access()';
}


}




/// @nodoc


class DropContextView_TotpSetup extends DropContextView {
  const DropContextView_TotpSetup({required this.session, required this.revision}): super._();
  

 final  String session;
 final  String revision;

/// Create a copy of DropContextView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DropContextView_TotpSetupCopyWith<DropContextView_TotpSetup> get copyWith => _$DropContextView_TotpSetupCopyWithImpl<DropContextView_TotpSetup>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DropContextView_TotpSetup&&(identical(other.session, session) || other.session == session)&&(identical(other.revision, revision) || other.revision == revision));
}


@override
int get hashCode => Object.hash(runtimeType,session,revision);

@override
String toString() {
  return 'DropContextView.totpSetup(session: $session, revision: $revision)';
}


}

/// @nodoc
abstract mixin class $DropContextView_TotpSetupCopyWith<$Res> implements $DropContextViewCopyWith<$Res> {
  factory $DropContextView_TotpSetupCopyWith(DropContextView_TotpSetup value, $Res Function(DropContextView_TotpSetup) _then) = _$DropContextView_TotpSetupCopyWithImpl;
@useResult
$Res call({
 String session, String revision
});




}
/// @nodoc
class _$DropContextView_TotpSetupCopyWithImpl<$Res>
    implements $DropContextView_TotpSetupCopyWith<$Res> {
  _$DropContextView_TotpSetupCopyWithImpl(this._self, this._then);

  final DropContextView_TotpSetup _self;
  final $Res Function(DropContextView_TotpSetup) _then;

/// Create a copy of DropContextView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? session = null,Object? revision = null,}) {
  return _then(DropContextView_TotpSetup(
session: null == session ? _self.session : session // ignore: cast_nullable_to_non_nullable
as String,revision: null == revision ? _self.revision : revision // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
