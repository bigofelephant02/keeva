// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'session_views.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ClipboardFieldView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ClipboardFieldView()';
}


}

/// @nodoc
class $ClipboardFieldViewCopyWith<$Res>  {
$ClipboardFieldViewCopyWith(ClipboardFieldView _, $Res Function(ClipboardFieldView) __);
}


/// Adds pattern-matching-related methods to [ClipboardFieldView].
extension ClipboardFieldViewPatterns on ClipboardFieldView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( ClipboardFieldView_Username value)?  username,TResult Function( ClipboardFieldView_Password value)?  password,TResult Function( ClipboardFieldView_Url value)?  url,TResult Function( ClipboardFieldView_Notes value)?  notes,TResult Function( ClipboardFieldView_Totp value)?  totp,TResult Function( ClipboardFieldView_GeneratedPassword value)?  generatedPassword,TResult Function( ClipboardFieldView_Custom value)?  custom,required TResult orElse(),}){
final _that = this;
switch (_that) {
case ClipboardFieldView_Username() when username != null:
return username(_that);case ClipboardFieldView_Password() when password != null:
return password(_that);case ClipboardFieldView_Url() when url != null:
return url(_that);case ClipboardFieldView_Notes() when notes != null:
return notes(_that);case ClipboardFieldView_Totp() when totp != null:
return totp(_that);case ClipboardFieldView_GeneratedPassword() when generatedPassword != null:
return generatedPassword(_that);case ClipboardFieldView_Custom() when custom != null:
return custom(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( ClipboardFieldView_Username value)  username,required TResult Function( ClipboardFieldView_Password value)  password,required TResult Function( ClipboardFieldView_Url value)  url,required TResult Function( ClipboardFieldView_Notes value)  notes,required TResult Function( ClipboardFieldView_Totp value)  totp,required TResult Function( ClipboardFieldView_GeneratedPassword value)  generatedPassword,required TResult Function( ClipboardFieldView_Custom value)  custom,}){
final _that = this;
switch (_that) {
case ClipboardFieldView_Username():
return username(_that);case ClipboardFieldView_Password():
return password(_that);case ClipboardFieldView_Url():
return url(_that);case ClipboardFieldView_Notes():
return notes(_that);case ClipboardFieldView_Totp():
return totp(_that);case ClipboardFieldView_GeneratedPassword():
return generatedPassword(_that);case ClipboardFieldView_Custom():
return custom(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( ClipboardFieldView_Username value)?  username,TResult? Function( ClipboardFieldView_Password value)?  password,TResult? Function( ClipboardFieldView_Url value)?  url,TResult? Function( ClipboardFieldView_Notes value)?  notes,TResult? Function( ClipboardFieldView_Totp value)?  totp,TResult? Function( ClipboardFieldView_GeneratedPassword value)?  generatedPassword,TResult? Function( ClipboardFieldView_Custom value)?  custom,}){
final _that = this;
switch (_that) {
case ClipboardFieldView_Username() when username != null:
return username(_that);case ClipboardFieldView_Password() when password != null:
return password(_that);case ClipboardFieldView_Url() when url != null:
return url(_that);case ClipboardFieldView_Notes() when notes != null:
return notes(_that);case ClipboardFieldView_Totp() when totp != null:
return totp(_that);case ClipboardFieldView_GeneratedPassword() when generatedPassword != null:
return generatedPassword(_that);case ClipboardFieldView_Custom() when custom != null:
return custom(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  username,TResult Function()?  password,TResult Function()?  url,TResult Function()?  notes,TResult Function()?  totp,TResult Function()?  generatedPassword,TResult Function( String field0)?  custom,required TResult orElse(),}) {final _that = this;
switch (_that) {
case ClipboardFieldView_Username() when username != null:
return username();case ClipboardFieldView_Password() when password != null:
return password();case ClipboardFieldView_Url() when url != null:
return url();case ClipboardFieldView_Notes() when notes != null:
return notes();case ClipboardFieldView_Totp() when totp != null:
return totp();case ClipboardFieldView_GeneratedPassword() when generatedPassword != null:
return generatedPassword();case ClipboardFieldView_Custom() when custom != null:
return custom(_that.field0);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  username,required TResult Function()  password,required TResult Function()  url,required TResult Function()  notes,required TResult Function()  totp,required TResult Function()  generatedPassword,required TResult Function( String field0)  custom,}) {final _that = this;
switch (_that) {
case ClipboardFieldView_Username():
return username();case ClipboardFieldView_Password():
return password();case ClipboardFieldView_Url():
return url();case ClipboardFieldView_Notes():
return notes();case ClipboardFieldView_Totp():
return totp();case ClipboardFieldView_GeneratedPassword():
return generatedPassword();case ClipboardFieldView_Custom():
return custom(_that.field0);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  username,TResult? Function()?  password,TResult? Function()?  url,TResult? Function()?  notes,TResult? Function()?  totp,TResult? Function()?  generatedPassword,TResult? Function( String field0)?  custom,}) {final _that = this;
switch (_that) {
case ClipboardFieldView_Username() when username != null:
return username();case ClipboardFieldView_Password() when password != null:
return password();case ClipboardFieldView_Url() when url != null:
return url();case ClipboardFieldView_Notes() when notes != null:
return notes();case ClipboardFieldView_Totp() when totp != null:
return totp();case ClipboardFieldView_GeneratedPassword() when generatedPassword != null:
return generatedPassword();case ClipboardFieldView_Custom() when custom != null:
return custom(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class ClipboardFieldView_Username extends ClipboardFieldView {
  const ClipboardFieldView_Username(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView_Username);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ClipboardFieldView.username()';
}


}




/// @nodoc


class ClipboardFieldView_Password extends ClipboardFieldView {
  const ClipboardFieldView_Password(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView_Password);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ClipboardFieldView.password()';
}


}




/// @nodoc


class ClipboardFieldView_Url extends ClipboardFieldView {
  const ClipboardFieldView_Url(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView_Url);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ClipboardFieldView.url()';
}


}




/// @nodoc


class ClipboardFieldView_Notes extends ClipboardFieldView {
  const ClipboardFieldView_Notes(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView_Notes);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ClipboardFieldView.notes()';
}


}




/// @nodoc


class ClipboardFieldView_Totp extends ClipboardFieldView {
  const ClipboardFieldView_Totp(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView_Totp);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ClipboardFieldView.totp()';
}


}




/// @nodoc


class ClipboardFieldView_GeneratedPassword extends ClipboardFieldView {
  const ClipboardFieldView_GeneratedPassword(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView_GeneratedPassword);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ClipboardFieldView.generatedPassword()';
}


}




/// @nodoc


class ClipboardFieldView_Custom extends ClipboardFieldView {
  const ClipboardFieldView_Custom(this.field0): super._();
  

 final  String field0;

/// Create a copy of ClipboardFieldView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ClipboardFieldView_CustomCopyWith<ClipboardFieldView_Custom> get copyWith => _$ClipboardFieldView_CustomCopyWithImpl<ClipboardFieldView_Custom>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ClipboardFieldView_Custom&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'ClipboardFieldView.custom(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $ClipboardFieldView_CustomCopyWith<$Res> implements $ClipboardFieldViewCopyWith<$Res> {
  factory $ClipboardFieldView_CustomCopyWith(ClipboardFieldView_Custom value, $Res Function(ClipboardFieldView_Custom) _then) = _$ClipboardFieldView_CustomCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$ClipboardFieldView_CustomCopyWithImpl<$Res>
    implements $ClipboardFieldView_CustomCopyWith<$Res> {
  _$ClipboardFieldView_CustomCopyWithImpl(this._self, this._then);

  final ClipboardFieldView_Custom _self;
  final $Res Function(ClipboardFieldView_Custom) _then;

/// Create a copy of ClipboardFieldView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(ClipboardFieldView_Custom(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$CreateDestinationView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CreateDestinationView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CreateDestinationView()';
}


}

/// @nodoc
class $CreateDestinationViewCopyWith<$Res>  {
$CreateDestinationViewCopyWith(CreateDestinationView _, $Res Function(CreateDestinationView) __);
}


/// Adds pattern-matching-related methods to [CreateDestinationView].
extension CreateDestinationViewPatterns on CreateDestinationView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( CreateDestinationView_Local value)?  local,TResult Function( CreateDestinationView_Remote value)?  remote,required TResult orElse(),}){
final _that = this;
switch (_that) {
case CreateDestinationView_Local() when local != null:
return local(_that);case CreateDestinationView_Remote() when remote != null:
return remote(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( CreateDestinationView_Local value)  local,required TResult Function( CreateDestinationView_Remote value)  remote,}){
final _that = this;
switch (_that) {
case CreateDestinationView_Local():
return local(_that);case CreateDestinationView_Remote():
return remote(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( CreateDestinationView_Local value)?  local,TResult? Function( CreateDestinationView_Remote value)?  remote,}){
final _that = this;
switch (_that) {
case CreateDestinationView_Local() when local != null:
return local(_that);case CreateDestinationView_Remote() when remote != null:
return remote(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  local,TResult Function( String connectionId,  String folderPath)?  remote,required TResult orElse(),}) {final _that = this;
switch (_that) {
case CreateDestinationView_Local() when local != null:
return local();case CreateDestinationView_Remote() when remote != null:
return remote(_that.connectionId,_that.folderPath);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  local,required TResult Function( String connectionId,  String folderPath)  remote,}) {final _that = this;
switch (_that) {
case CreateDestinationView_Local():
return local();case CreateDestinationView_Remote():
return remote(_that.connectionId,_that.folderPath);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  local,TResult? Function( String connectionId,  String folderPath)?  remote,}) {final _that = this;
switch (_that) {
case CreateDestinationView_Local() when local != null:
return local();case CreateDestinationView_Remote() when remote != null:
return remote(_that.connectionId,_that.folderPath);case _:
  return null;

}
}

}

/// @nodoc


class CreateDestinationView_Local extends CreateDestinationView {
  const CreateDestinationView_Local(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CreateDestinationView_Local);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'CreateDestinationView.local()';
}


}




/// @nodoc


class CreateDestinationView_Remote extends CreateDestinationView {
  const CreateDestinationView_Remote({required this.connectionId, required this.folderPath}): super._();
  

 final  String connectionId;
 final  String folderPath;

/// Create a copy of CreateDestinationView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CreateDestinationView_RemoteCopyWith<CreateDestinationView_Remote> get copyWith => _$CreateDestinationView_RemoteCopyWithImpl<CreateDestinationView_Remote>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CreateDestinationView_Remote&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId)&&(identical(other.folderPath, folderPath) || other.folderPath == folderPath));
}


@override
int get hashCode => Object.hash(runtimeType,connectionId,folderPath);

@override
String toString() {
  return 'CreateDestinationView.remote(connectionId: $connectionId, folderPath: $folderPath)';
}


}

/// @nodoc
abstract mixin class $CreateDestinationView_RemoteCopyWith<$Res> implements $CreateDestinationViewCopyWith<$Res> {
  factory $CreateDestinationView_RemoteCopyWith(CreateDestinationView_Remote value, $Res Function(CreateDestinationView_Remote) _then) = _$CreateDestinationView_RemoteCopyWithImpl;
@useResult
$Res call({
 String connectionId, String folderPath
});




}
/// @nodoc
class _$CreateDestinationView_RemoteCopyWithImpl<$Res>
    implements $CreateDestinationView_RemoteCopyWith<$Res> {
  _$CreateDestinationView_RemoteCopyWithImpl(this._self, this._then);

  final CreateDestinationView_Remote _self;
  final $Res Function(CreateDestinationView_Remote) _then;

/// Create a copy of CreateDestinationView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? connectionId = null,Object? folderPath = null,}) {
  return _then(CreateDestinationView_Remote(
connectionId: null == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String,folderPath: null == folderPath ? _self.folderPath : folderPath // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$CreatedKeyFileStateView {

 String? get displayName;
/// Create a copy of CreatedKeyFileStateView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CreatedKeyFileStateViewCopyWith<CreatedKeyFileStateView> get copyWith => _$CreatedKeyFileStateViewCopyWithImpl<CreatedKeyFileStateView>(this as CreatedKeyFileStateView, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CreatedKeyFileStateView&&(identical(other.displayName, displayName) || other.displayName == displayName));
}


@override
int get hashCode => Object.hash(runtimeType,displayName);

@override
String toString() {
  return 'CreatedKeyFileStateView(displayName: $displayName)';
}


}

/// @nodoc
abstract mixin class $CreatedKeyFileStateViewCopyWith<$Res>  {
  factory $CreatedKeyFileStateViewCopyWith(CreatedKeyFileStateView value, $Res Function(CreatedKeyFileStateView) _then) = _$CreatedKeyFileStateViewCopyWithImpl;
@useResult
$Res call({
 String? displayName
});




}
/// @nodoc
class _$CreatedKeyFileStateViewCopyWithImpl<$Res>
    implements $CreatedKeyFileStateViewCopyWith<$Res> {
  _$CreatedKeyFileStateViewCopyWithImpl(this._self, this._then);

  final CreatedKeyFileStateView _self;
  final $Res Function(CreatedKeyFileStateView) _then;

/// Create a copy of CreatedKeyFileStateView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? displayName = freezed,}) {
  return _then(_self.copyWith(
displayName: freezed == displayName ? _self.displayName : displayName // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}

}


/// Adds pattern-matching-related methods to [CreatedKeyFileStateView].
extension CreatedKeyFileStateViewPatterns on CreatedKeyFileStateView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( CreatedKeyFileStateView_Saved value)?  saved,TResult Function( CreatedKeyFileStateView_Uncertain value)?  uncertain,required TResult orElse(),}){
final _that = this;
switch (_that) {
case CreatedKeyFileStateView_Saved() when saved != null:
return saved(_that);case CreatedKeyFileStateView_Uncertain() when uncertain != null:
return uncertain(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( CreatedKeyFileStateView_Saved value)  saved,required TResult Function( CreatedKeyFileStateView_Uncertain value)  uncertain,}){
final _that = this;
switch (_that) {
case CreatedKeyFileStateView_Saved():
return saved(_that);case CreatedKeyFileStateView_Uncertain():
return uncertain(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( CreatedKeyFileStateView_Saved value)?  saved,TResult? Function( CreatedKeyFileStateView_Uncertain value)?  uncertain,}){
final _that = this;
switch (_that) {
case CreatedKeyFileStateView_Saved() when saved != null:
return saved(_that);case CreatedKeyFileStateView_Uncertain() when uncertain != null:
return uncertain(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String? displayName)?  saved,TResult Function( String? displayName)?  uncertain,required TResult orElse(),}) {final _that = this;
switch (_that) {
case CreatedKeyFileStateView_Saved() when saved != null:
return saved(_that.displayName);case CreatedKeyFileStateView_Uncertain() when uncertain != null:
return uncertain(_that.displayName);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String? displayName)  saved,required TResult Function( String? displayName)  uncertain,}) {final _that = this;
switch (_that) {
case CreatedKeyFileStateView_Saved():
return saved(_that.displayName);case CreatedKeyFileStateView_Uncertain():
return uncertain(_that.displayName);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String? displayName)?  saved,TResult? Function( String? displayName)?  uncertain,}) {final _that = this;
switch (_that) {
case CreatedKeyFileStateView_Saved() when saved != null:
return saved(_that.displayName);case CreatedKeyFileStateView_Uncertain() when uncertain != null:
return uncertain(_that.displayName);case _:
  return null;

}
}

}

/// @nodoc


class CreatedKeyFileStateView_Saved extends CreatedKeyFileStateView {
  const CreatedKeyFileStateView_Saved({this.displayName}): super._();
  

@override final  String? displayName;

/// Create a copy of CreatedKeyFileStateView
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CreatedKeyFileStateView_SavedCopyWith<CreatedKeyFileStateView_Saved> get copyWith => _$CreatedKeyFileStateView_SavedCopyWithImpl<CreatedKeyFileStateView_Saved>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CreatedKeyFileStateView_Saved&&(identical(other.displayName, displayName) || other.displayName == displayName));
}


@override
int get hashCode => Object.hash(runtimeType,displayName);

@override
String toString() {
  return 'CreatedKeyFileStateView.saved(displayName: $displayName)';
}


}

/// @nodoc
abstract mixin class $CreatedKeyFileStateView_SavedCopyWith<$Res> implements $CreatedKeyFileStateViewCopyWith<$Res> {
  factory $CreatedKeyFileStateView_SavedCopyWith(CreatedKeyFileStateView_Saved value, $Res Function(CreatedKeyFileStateView_Saved) _then) = _$CreatedKeyFileStateView_SavedCopyWithImpl;
@override @useResult
$Res call({
 String? displayName
});




}
/// @nodoc
class _$CreatedKeyFileStateView_SavedCopyWithImpl<$Res>
    implements $CreatedKeyFileStateView_SavedCopyWith<$Res> {
  _$CreatedKeyFileStateView_SavedCopyWithImpl(this._self, this._then);

  final CreatedKeyFileStateView_Saved _self;
  final $Res Function(CreatedKeyFileStateView_Saved) _then;

/// Create a copy of CreatedKeyFileStateView
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? displayName = freezed,}) {
  return _then(CreatedKeyFileStateView_Saved(
displayName: freezed == displayName ? _self.displayName : displayName // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc


class CreatedKeyFileStateView_Uncertain extends CreatedKeyFileStateView {
  const CreatedKeyFileStateView_Uncertain({this.displayName}): super._();
  

@override final  String? displayName;

/// Create a copy of CreatedKeyFileStateView
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CreatedKeyFileStateView_UncertainCopyWith<CreatedKeyFileStateView_Uncertain> get copyWith => _$CreatedKeyFileStateView_UncertainCopyWithImpl<CreatedKeyFileStateView_Uncertain>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CreatedKeyFileStateView_Uncertain&&(identical(other.displayName, displayName) || other.displayName == displayName));
}


@override
int get hashCode => Object.hash(runtimeType,displayName);

@override
String toString() {
  return 'CreatedKeyFileStateView.uncertain(displayName: $displayName)';
}


}

/// @nodoc
abstract mixin class $CreatedKeyFileStateView_UncertainCopyWith<$Res> implements $CreatedKeyFileStateViewCopyWith<$Res> {
  factory $CreatedKeyFileStateView_UncertainCopyWith(CreatedKeyFileStateView_Uncertain value, $Res Function(CreatedKeyFileStateView_Uncertain) _then) = _$CreatedKeyFileStateView_UncertainCopyWithImpl;
@override @useResult
$Res call({
 String? displayName
});




}
/// @nodoc
class _$CreatedKeyFileStateView_UncertainCopyWithImpl<$Res>
    implements $CreatedKeyFileStateView_UncertainCopyWith<$Res> {
  _$CreatedKeyFileStateView_UncertainCopyWithImpl(this._self, this._then);

  final CreatedKeyFileStateView_Uncertain _self;
  final $Res Function(CreatedKeyFileStateView_Uncertain) _then;

/// Create a copy of CreatedKeyFileStateView
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? displayName = freezed,}) {
  return _then(CreatedKeyFileStateView_Uncertain(
displayName: freezed == displayName ? _self.displayName : displayName // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc
mixin _$EffectView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EffectView()';
}


}

/// @nodoc
class $EffectViewCopyWith<$Res>  {
$EffectViewCopyWith(EffectView _, $Res Function(EffectView) __);
}


/// Adds pattern-matching-related methods to [EffectView].
extension EffectViewPatterns on EffectView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( EffectView_PickOpenFile value)?  pickOpenFile,TResult Function( EffectView_PickSaveFile value)?  pickSaveFile,TResult Function( EffectView_LocalIpcListen value)?  localIpcListen,TResult Function( EffectView_LocalIpcStop value)?  localIpcStop,TResult Function( EffectView_LocalIpcSend value)?  localIpcSend,TResult Function( EffectView_LocalIpcClose value)?  localIpcClose,TResult Function( EffectView_CreateReference value)?  createReference,TResult Function( EffectView_ReleaseReference value)?  releaseReference,TResult Function( EffectView_DiscardHandle value)?  discardHandle,TResult Function( EffectView_ReadFile value)?  readFile,TResult Function( EffectView_AtomicReplace value)?  atomicReplace,TResult Function( EffectView_WriteNewFile value)?  writeNewFile,TResult Function( EffectView_DiscardSaveGrant value)?  discardSaveGrant,TResult Function( EffectView_KeychainPut value)?  keychainPut,TResult Function( EffectView_KeychainGet value)?  keychainGet,TResult Function( EffectView_KeychainDelete value)?  keychainDelete,TResult Function( EffectView_KeychainList value)?  keychainList,TResult Function( EffectView_BiometricCapability value)?  biometricCapability,TResult Function( EffectView_ClipboardReadImage value)?  clipboardReadImage,TResult Function( EffectView_CaptureScreenImage value)?  captureScreenImage,TResult Function( EffectView_PickPhotoImage value)?  pickPhotoImage,TResult Function( EffectView_CaptureCameraImage value)?  captureCameraImage,TResult Function( EffectView_ClipboardWrite value)?  clipboardWrite,TResult Function( EffectView_ClipboardClearIfToken value)?  clipboardClearIfToken,TResult Function( EffectView_OpenUrl value)?  openUrl,TResult Function( EffectView_OpenWebAuth value)?  openWebAuth,TResult Function( EffectView_RunHttpTask value)?  runHttpTask,TResult Function( EffectView_RevealInFileManager value)?  revealInFileManager,TResult Function( EffectView_SetStatusItem value)?  setStatusItem,TResult Function( EffectView_ActivateWindow value)?  activateWindow,TResult Function( EffectView_HideWindow value)?  hideWindow,TResult Function( EffectView_RequestApplicationTermination value)?  requestApplicationTermination,TResult Function( EffectView_WakeAt value)?  wakeAt,required TResult orElse(),}){
final _that = this;
switch (_that) {
case EffectView_PickOpenFile() when pickOpenFile != null:
return pickOpenFile(_that);case EffectView_PickSaveFile() when pickSaveFile != null:
return pickSaveFile(_that);case EffectView_LocalIpcListen() when localIpcListen != null:
return localIpcListen(_that);case EffectView_LocalIpcStop() when localIpcStop != null:
return localIpcStop(_that);case EffectView_LocalIpcSend() when localIpcSend != null:
return localIpcSend(_that);case EffectView_LocalIpcClose() when localIpcClose != null:
return localIpcClose(_that);case EffectView_CreateReference() when createReference != null:
return createReference(_that);case EffectView_ReleaseReference() when releaseReference != null:
return releaseReference(_that);case EffectView_DiscardHandle() when discardHandle != null:
return discardHandle(_that);case EffectView_ReadFile() when readFile != null:
return readFile(_that);case EffectView_AtomicReplace() when atomicReplace != null:
return atomicReplace(_that);case EffectView_WriteNewFile() when writeNewFile != null:
return writeNewFile(_that);case EffectView_DiscardSaveGrant() when discardSaveGrant != null:
return discardSaveGrant(_that);case EffectView_KeychainPut() when keychainPut != null:
return keychainPut(_that);case EffectView_KeychainGet() when keychainGet != null:
return keychainGet(_that);case EffectView_KeychainDelete() when keychainDelete != null:
return keychainDelete(_that);case EffectView_KeychainList() when keychainList != null:
return keychainList(_that);case EffectView_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that);case EffectView_ClipboardReadImage() when clipboardReadImage != null:
return clipboardReadImage(_that);case EffectView_CaptureScreenImage() when captureScreenImage != null:
return captureScreenImage(_that);case EffectView_PickPhotoImage() when pickPhotoImage != null:
return pickPhotoImage(_that);case EffectView_CaptureCameraImage() when captureCameraImage != null:
return captureCameraImage(_that);case EffectView_ClipboardWrite() when clipboardWrite != null:
return clipboardWrite(_that);case EffectView_ClipboardClearIfToken() when clipboardClearIfToken != null:
return clipboardClearIfToken(_that);case EffectView_OpenUrl() when openUrl != null:
return openUrl(_that);case EffectView_OpenWebAuth() when openWebAuth != null:
return openWebAuth(_that);case EffectView_RunHttpTask() when runHttpTask != null:
return runHttpTask(_that);case EffectView_RevealInFileManager() when revealInFileManager != null:
return revealInFileManager(_that);case EffectView_SetStatusItem() when setStatusItem != null:
return setStatusItem(_that);case EffectView_ActivateWindow() when activateWindow != null:
return activateWindow(_that);case EffectView_HideWindow() when hideWindow != null:
return hideWindow(_that);case EffectView_RequestApplicationTermination() when requestApplicationTermination != null:
return requestApplicationTermination(_that);case EffectView_WakeAt() when wakeAt != null:
return wakeAt(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( EffectView_PickOpenFile value)  pickOpenFile,required TResult Function( EffectView_PickSaveFile value)  pickSaveFile,required TResult Function( EffectView_LocalIpcListen value)  localIpcListen,required TResult Function( EffectView_LocalIpcStop value)  localIpcStop,required TResult Function( EffectView_LocalIpcSend value)  localIpcSend,required TResult Function( EffectView_LocalIpcClose value)  localIpcClose,required TResult Function( EffectView_CreateReference value)  createReference,required TResult Function( EffectView_ReleaseReference value)  releaseReference,required TResult Function( EffectView_DiscardHandle value)  discardHandle,required TResult Function( EffectView_ReadFile value)  readFile,required TResult Function( EffectView_AtomicReplace value)  atomicReplace,required TResult Function( EffectView_WriteNewFile value)  writeNewFile,required TResult Function( EffectView_DiscardSaveGrant value)  discardSaveGrant,required TResult Function( EffectView_KeychainPut value)  keychainPut,required TResult Function( EffectView_KeychainGet value)  keychainGet,required TResult Function( EffectView_KeychainDelete value)  keychainDelete,required TResult Function( EffectView_KeychainList value)  keychainList,required TResult Function( EffectView_BiometricCapability value)  biometricCapability,required TResult Function( EffectView_ClipboardReadImage value)  clipboardReadImage,required TResult Function( EffectView_CaptureScreenImage value)  captureScreenImage,required TResult Function( EffectView_PickPhotoImage value)  pickPhotoImage,required TResult Function( EffectView_CaptureCameraImage value)  captureCameraImage,required TResult Function( EffectView_ClipboardWrite value)  clipboardWrite,required TResult Function( EffectView_ClipboardClearIfToken value)  clipboardClearIfToken,required TResult Function( EffectView_OpenUrl value)  openUrl,required TResult Function( EffectView_OpenWebAuth value)  openWebAuth,required TResult Function( EffectView_RunHttpTask value)  runHttpTask,required TResult Function( EffectView_RevealInFileManager value)  revealInFileManager,required TResult Function( EffectView_SetStatusItem value)  setStatusItem,required TResult Function( EffectView_ActivateWindow value)  activateWindow,required TResult Function( EffectView_HideWindow value)  hideWindow,required TResult Function( EffectView_RequestApplicationTermination value)  requestApplicationTermination,required TResult Function( EffectView_WakeAt value)  wakeAt,}){
final _that = this;
switch (_that) {
case EffectView_PickOpenFile():
return pickOpenFile(_that);case EffectView_PickSaveFile():
return pickSaveFile(_that);case EffectView_LocalIpcListen():
return localIpcListen(_that);case EffectView_LocalIpcStop():
return localIpcStop(_that);case EffectView_LocalIpcSend():
return localIpcSend(_that);case EffectView_LocalIpcClose():
return localIpcClose(_that);case EffectView_CreateReference():
return createReference(_that);case EffectView_ReleaseReference():
return releaseReference(_that);case EffectView_DiscardHandle():
return discardHandle(_that);case EffectView_ReadFile():
return readFile(_that);case EffectView_AtomicReplace():
return atomicReplace(_that);case EffectView_WriteNewFile():
return writeNewFile(_that);case EffectView_DiscardSaveGrant():
return discardSaveGrant(_that);case EffectView_KeychainPut():
return keychainPut(_that);case EffectView_KeychainGet():
return keychainGet(_that);case EffectView_KeychainDelete():
return keychainDelete(_that);case EffectView_KeychainList():
return keychainList(_that);case EffectView_BiometricCapability():
return biometricCapability(_that);case EffectView_ClipboardReadImage():
return clipboardReadImage(_that);case EffectView_CaptureScreenImage():
return captureScreenImage(_that);case EffectView_PickPhotoImage():
return pickPhotoImage(_that);case EffectView_CaptureCameraImage():
return captureCameraImage(_that);case EffectView_ClipboardWrite():
return clipboardWrite(_that);case EffectView_ClipboardClearIfToken():
return clipboardClearIfToken(_that);case EffectView_OpenUrl():
return openUrl(_that);case EffectView_OpenWebAuth():
return openWebAuth(_that);case EffectView_RunHttpTask():
return runHttpTask(_that);case EffectView_RevealInFileManager():
return revealInFileManager(_that);case EffectView_SetStatusItem():
return setStatusItem(_that);case EffectView_ActivateWindow():
return activateWindow(_that);case EffectView_HideWindow():
return hideWindow(_that);case EffectView_RequestApplicationTermination():
return requestApplicationTermination(_that);case EffectView_WakeAt():
return wakeAt(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( EffectView_PickOpenFile value)?  pickOpenFile,TResult? Function( EffectView_PickSaveFile value)?  pickSaveFile,TResult? Function( EffectView_LocalIpcListen value)?  localIpcListen,TResult? Function( EffectView_LocalIpcStop value)?  localIpcStop,TResult? Function( EffectView_LocalIpcSend value)?  localIpcSend,TResult? Function( EffectView_LocalIpcClose value)?  localIpcClose,TResult? Function( EffectView_CreateReference value)?  createReference,TResult? Function( EffectView_ReleaseReference value)?  releaseReference,TResult? Function( EffectView_DiscardHandle value)?  discardHandle,TResult? Function( EffectView_ReadFile value)?  readFile,TResult? Function( EffectView_AtomicReplace value)?  atomicReplace,TResult? Function( EffectView_WriteNewFile value)?  writeNewFile,TResult? Function( EffectView_DiscardSaveGrant value)?  discardSaveGrant,TResult? Function( EffectView_KeychainPut value)?  keychainPut,TResult? Function( EffectView_KeychainGet value)?  keychainGet,TResult? Function( EffectView_KeychainDelete value)?  keychainDelete,TResult? Function( EffectView_KeychainList value)?  keychainList,TResult? Function( EffectView_BiometricCapability value)?  biometricCapability,TResult? Function( EffectView_ClipboardReadImage value)?  clipboardReadImage,TResult? Function( EffectView_CaptureScreenImage value)?  captureScreenImage,TResult? Function( EffectView_PickPhotoImage value)?  pickPhotoImage,TResult? Function( EffectView_CaptureCameraImage value)?  captureCameraImage,TResult? Function( EffectView_ClipboardWrite value)?  clipboardWrite,TResult? Function( EffectView_ClipboardClearIfToken value)?  clipboardClearIfToken,TResult? Function( EffectView_OpenUrl value)?  openUrl,TResult? Function( EffectView_OpenWebAuth value)?  openWebAuth,TResult? Function( EffectView_RunHttpTask value)?  runHttpTask,TResult? Function( EffectView_RevealInFileManager value)?  revealInFileManager,TResult? Function( EffectView_SetStatusItem value)?  setStatusItem,TResult? Function( EffectView_ActivateWindow value)?  activateWindow,TResult? Function( EffectView_HideWindow value)?  hideWindow,TResult? Function( EffectView_RequestApplicationTermination value)?  requestApplicationTermination,TResult? Function( EffectView_WakeAt value)?  wakeAt,}){
final _that = this;
switch (_that) {
case EffectView_PickOpenFile() when pickOpenFile != null:
return pickOpenFile(_that);case EffectView_PickSaveFile() when pickSaveFile != null:
return pickSaveFile(_that);case EffectView_LocalIpcListen() when localIpcListen != null:
return localIpcListen(_that);case EffectView_LocalIpcStop() when localIpcStop != null:
return localIpcStop(_that);case EffectView_LocalIpcSend() when localIpcSend != null:
return localIpcSend(_that);case EffectView_LocalIpcClose() when localIpcClose != null:
return localIpcClose(_that);case EffectView_CreateReference() when createReference != null:
return createReference(_that);case EffectView_ReleaseReference() when releaseReference != null:
return releaseReference(_that);case EffectView_DiscardHandle() when discardHandle != null:
return discardHandle(_that);case EffectView_ReadFile() when readFile != null:
return readFile(_that);case EffectView_AtomicReplace() when atomicReplace != null:
return atomicReplace(_that);case EffectView_WriteNewFile() when writeNewFile != null:
return writeNewFile(_that);case EffectView_DiscardSaveGrant() when discardSaveGrant != null:
return discardSaveGrant(_that);case EffectView_KeychainPut() when keychainPut != null:
return keychainPut(_that);case EffectView_KeychainGet() when keychainGet != null:
return keychainGet(_that);case EffectView_KeychainDelete() when keychainDelete != null:
return keychainDelete(_that);case EffectView_KeychainList() when keychainList != null:
return keychainList(_that);case EffectView_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that);case EffectView_ClipboardReadImage() when clipboardReadImage != null:
return clipboardReadImage(_that);case EffectView_CaptureScreenImage() when captureScreenImage != null:
return captureScreenImage(_that);case EffectView_PickPhotoImage() when pickPhotoImage != null:
return pickPhotoImage(_that);case EffectView_CaptureCameraImage() when captureCameraImage != null:
return captureCameraImage(_that);case EffectView_ClipboardWrite() when clipboardWrite != null:
return clipboardWrite(_that);case EffectView_ClipboardClearIfToken() when clipboardClearIfToken != null:
return clipboardClearIfToken(_that);case EffectView_OpenUrl() when openUrl != null:
return openUrl(_that);case EffectView_OpenWebAuth() when openWebAuth != null:
return openWebAuth(_that);case EffectView_RunHttpTask() when runHttpTask != null:
return runHttpTask(_that);case EffectView_RevealInFileManager() when revealInFileManager != null:
return revealInFileManager(_that);case EffectView_SetStatusItem() when setStatusItem != null:
return setStatusItem(_that);case EffectView_ActivateWindow() when activateWindow != null:
return activateWindow(_that);case EffectView_HideWindow() when hideWindow != null:
return hideWindow(_that);case EffectView_RequestApplicationTermination() when requestApplicationTermination != null:
return requestApplicationTermination(_that);case EffectView_WakeAt() when wakeAt != null:
return wakeAt(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( BigInt token,  List<String> extensions)?  pickOpenFile,TResult Function( BigInt token,  String suggestedName,  List<String> extensions)?  pickSaveFile,TResult Function( BigInt token,  String endpoint)?  localIpcListen,TResult Function( BigInt token,  String endpoint)?  localIpcStop,TResult Function( BigInt token,  String connectionId,  Uint8List bytes)?  localIpcSend,TResult Function( BigInt token,  String connectionId)?  localIpcClose,TResult Function( BigInt token,  String handle)?  createReference,TResult Function( String reference)?  releaseReference,TResult Function( String handle)?  discardHandle,TResult Function( BigInt token,  String reference,  BigInt maxBytes)?  readFile,TResult Function( BigInt token,  String reference,  Uint8List bytes)?  atomicReplace,TResult Function( BigInt token,  String grant,  Uint8List bytes)?  writeNewFile,TResult Function( String grant)?  discardSaveGrant,TResult Function( BigInt token,  String account,  String policy,  Uint8List bytes)?  keychainPut,TResult Function( BigInt token,  String account,  bool interactive)?  keychainGet,TResult Function( BigInt token,  String account)?  keychainDelete,TResult Function( BigInt token)?  keychainList,TResult Function( BigInt token)?  biometricCapability,TResult Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)?  clipboardReadImage,TResult Function( BigInt token,  int? displayId,  bool excludeSelf,  int maxEdgePx,  BigInt maxBytes)?  captureScreenImage,TResult Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)?  pickPhotoImage,TResult Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)?  captureCameraImage,TResult Function( BigInt token,  String text,  bool concealed)?  clipboardWrite,TResult Function( BigInt token,  String clipboardToken)?  clipboardClearIfToken,TResult Function( BigInt token,  String url)?  openUrl,TResult Function( BigInt token,  String authUrl,  String callbackScheme)?  openWebAuth,TResult Function( BigInt token,  bool mutating)?  runHttpTask,TResult Function( String reference)?  revealInFileManager,TResult Function( StatusItemView? item)?  setStatusItem,TResult Function()?  activateWindow,TResult Function()?  hideWindow,TResult Function()?  requestApplicationTermination,TResult Function( BigInt atMs)?  wakeAt,required TResult orElse(),}) {final _that = this;
switch (_that) {
case EffectView_PickOpenFile() when pickOpenFile != null:
return pickOpenFile(_that.token,_that.extensions);case EffectView_PickSaveFile() when pickSaveFile != null:
return pickSaveFile(_that.token,_that.suggestedName,_that.extensions);case EffectView_LocalIpcListen() when localIpcListen != null:
return localIpcListen(_that.token,_that.endpoint);case EffectView_LocalIpcStop() when localIpcStop != null:
return localIpcStop(_that.token,_that.endpoint);case EffectView_LocalIpcSend() when localIpcSend != null:
return localIpcSend(_that.token,_that.connectionId,_that.bytes);case EffectView_LocalIpcClose() when localIpcClose != null:
return localIpcClose(_that.token,_that.connectionId);case EffectView_CreateReference() when createReference != null:
return createReference(_that.token,_that.handle);case EffectView_ReleaseReference() when releaseReference != null:
return releaseReference(_that.reference);case EffectView_DiscardHandle() when discardHandle != null:
return discardHandle(_that.handle);case EffectView_ReadFile() when readFile != null:
return readFile(_that.token,_that.reference,_that.maxBytes);case EffectView_AtomicReplace() when atomicReplace != null:
return atomicReplace(_that.token,_that.reference,_that.bytes);case EffectView_WriteNewFile() when writeNewFile != null:
return writeNewFile(_that.token,_that.grant,_that.bytes);case EffectView_DiscardSaveGrant() when discardSaveGrant != null:
return discardSaveGrant(_that.grant);case EffectView_KeychainPut() when keychainPut != null:
return keychainPut(_that.token,_that.account,_that.policy,_that.bytes);case EffectView_KeychainGet() when keychainGet != null:
return keychainGet(_that.token,_that.account,_that.interactive);case EffectView_KeychainDelete() when keychainDelete != null:
return keychainDelete(_that.token,_that.account);case EffectView_KeychainList() when keychainList != null:
return keychainList(_that.token);case EffectView_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that.token);case EffectView_ClipboardReadImage() when clipboardReadImage != null:
return clipboardReadImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_CaptureScreenImage() when captureScreenImage != null:
return captureScreenImage(_that.token,_that.displayId,_that.excludeSelf,_that.maxEdgePx,_that.maxBytes);case EffectView_PickPhotoImage() when pickPhotoImage != null:
return pickPhotoImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_CaptureCameraImage() when captureCameraImage != null:
return captureCameraImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_ClipboardWrite() when clipboardWrite != null:
return clipboardWrite(_that.token,_that.text,_that.concealed);case EffectView_ClipboardClearIfToken() when clipboardClearIfToken != null:
return clipboardClearIfToken(_that.token,_that.clipboardToken);case EffectView_OpenUrl() when openUrl != null:
return openUrl(_that.token,_that.url);case EffectView_OpenWebAuth() when openWebAuth != null:
return openWebAuth(_that.token,_that.authUrl,_that.callbackScheme);case EffectView_RunHttpTask() when runHttpTask != null:
return runHttpTask(_that.token,_that.mutating);case EffectView_RevealInFileManager() when revealInFileManager != null:
return revealInFileManager(_that.reference);case EffectView_SetStatusItem() when setStatusItem != null:
return setStatusItem(_that.item);case EffectView_ActivateWindow() when activateWindow != null:
return activateWindow();case EffectView_HideWindow() when hideWindow != null:
return hideWindow();case EffectView_RequestApplicationTermination() when requestApplicationTermination != null:
return requestApplicationTermination();case EffectView_WakeAt() when wakeAt != null:
return wakeAt(_that.atMs);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( BigInt token,  List<String> extensions)  pickOpenFile,required TResult Function( BigInt token,  String suggestedName,  List<String> extensions)  pickSaveFile,required TResult Function( BigInt token,  String endpoint)  localIpcListen,required TResult Function( BigInt token,  String endpoint)  localIpcStop,required TResult Function( BigInt token,  String connectionId,  Uint8List bytes)  localIpcSend,required TResult Function( BigInt token,  String connectionId)  localIpcClose,required TResult Function( BigInt token,  String handle)  createReference,required TResult Function( String reference)  releaseReference,required TResult Function( String handle)  discardHandle,required TResult Function( BigInt token,  String reference,  BigInt maxBytes)  readFile,required TResult Function( BigInt token,  String reference,  Uint8List bytes)  atomicReplace,required TResult Function( BigInt token,  String grant,  Uint8List bytes)  writeNewFile,required TResult Function( String grant)  discardSaveGrant,required TResult Function( BigInt token,  String account,  String policy,  Uint8List bytes)  keychainPut,required TResult Function( BigInt token,  String account,  bool interactive)  keychainGet,required TResult Function( BigInt token,  String account)  keychainDelete,required TResult Function( BigInt token)  keychainList,required TResult Function( BigInt token)  biometricCapability,required TResult Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)  clipboardReadImage,required TResult Function( BigInt token,  int? displayId,  bool excludeSelf,  int maxEdgePx,  BigInt maxBytes)  captureScreenImage,required TResult Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)  pickPhotoImage,required TResult Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)  captureCameraImage,required TResult Function( BigInt token,  String text,  bool concealed)  clipboardWrite,required TResult Function( BigInt token,  String clipboardToken)  clipboardClearIfToken,required TResult Function( BigInt token,  String url)  openUrl,required TResult Function( BigInt token,  String authUrl,  String callbackScheme)  openWebAuth,required TResult Function( BigInt token,  bool mutating)  runHttpTask,required TResult Function( String reference)  revealInFileManager,required TResult Function( StatusItemView? item)  setStatusItem,required TResult Function()  activateWindow,required TResult Function()  hideWindow,required TResult Function()  requestApplicationTermination,required TResult Function( BigInt atMs)  wakeAt,}) {final _that = this;
switch (_that) {
case EffectView_PickOpenFile():
return pickOpenFile(_that.token,_that.extensions);case EffectView_PickSaveFile():
return pickSaveFile(_that.token,_that.suggestedName,_that.extensions);case EffectView_LocalIpcListen():
return localIpcListen(_that.token,_that.endpoint);case EffectView_LocalIpcStop():
return localIpcStop(_that.token,_that.endpoint);case EffectView_LocalIpcSend():
return localIpcSend(_that.token,_that.connectionId,_that.bytes);case EffectView_LocalIpcClose():
return localIpcClose(_that.token,_that.connectionId);case EffectView_CreateReference():
return createReference(_that.token,_that.handle);case EffectView_ReleaseReference():
return releaseReference(_that.reference);case EffectView_DiscardHandle():
return discardHandle(_that.handle);case EffectView_ReadFile():
return readFile(_that.token,_that.reference,_that.maxBytes);case EffectView_AtomicReplace():
return atomicReplace(_that.token,_that.reference,_that.bytes);case EffectView_WriteNewFile():
return writeNewFile(_that.token,_that.grant,_that.bytes);case EffectView_DiscardSaveGrant():
return discardSaveGrant(_that.grant);case EffectView_KeychainPut():
return keychainPut(_that.token,_that.account,_that.policy,_that.bytes);case EffectView_KeychainGet():
return keychainGet(_that.token,_that.account,_that.interactive);case EffectView_KeychainDelete():
return keychainDelete(_that.token,_that.account);case EffectView_KeychainList():
return keychainList(_that.token);case EffectView_BiometricCapability():
return biometricCapability(_that.token);case EffectView_ClipboardReadImage():
return clipboardReadImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_CaptureScreenImage():
return captureScreenImage(_that.token,_that.displayId,_that.excludeSelf,_that.maxEdgePx,_that.maxBytes);case EffectView_PickPhotoImage():
return pickPhotoImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_CaptureCameraImage():
return captureCameraImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_ClipboardWrite():
return clipboardWrite(_that.token,_that.text,_that.concealed);case EffectView_ClipboardClearIfToken():
return clipboardClearIfToken(_that.token,_that.clipboardToken);case EffectView_OpenUrl():
return openUrl(_that.token,_that.url);case EffectView_OpenWebAuth():
return openWebAuth(_that.token,_that.authUrl,_that.callbackScheme);case EffectView_RunHttpTask():
return runHttpTask(_that.token,_that.mutating);case EffectView_RevealInFileManager():
return revealInFileManager(_that.reference);case EffectView_SetStatusItem():
return setStatusItem(_that.item);case EffectView_ActivateWindow():
return activateWindow();case EffectView_HideWindow():
return hideWindow();case EffectView_RequestApplicationTermination():
return requestApplicationTermination();case EffectView_WakeAt():
return wakeAt(_that.atMs);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( BigInt token,  List<String> extensions)?  pickOpenFile,TResult? Function( BigInt token,  String suggestedName,  List<String> extensions)?  pickSaveFile,TResult? Function( BigInt token,  String endpoint)?  localIpcListen,TResult? Function( BigInt token,  String endpoint)?  localIpcStop,TResult? Function( BigInt token,  String connectionId,  Uint8List bytes)?  localIpcSend,TResult? Function( BigInt token,  String connectionId)?  localIpcClose,TResult? Function( BigInt token,  String handle)?  createReference,TResult? Function( String reference)?  releaseReference,TResult? Function( String handle)?  discardHandle,TResult? Function( BigInt token,  String reference,  BigInt maxBytes)?  readFile,TResult? Function( BigInt token,  String reference,  Uint8List bytes)?  atomicReplace,TResult? Function( BigInt token,  String grant,  Uint8List bytes)?  writeNewFile,TResult? Function( String grant)?  discardSaveGrant,TResult? Function( BigInt token,  String account,  String policy,  Uint8List bytes)?  keychainPut,TResult? Function( BigInt token,  String account,  bool interactive)?  keychainGet,TResult? Function( BigInt token,  String account)?  keychainDelete,TResult? Function( BigInt token)?  keychainList,TResult? Function( BigInt token)?  biometricCapability,TResult? Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)?  clipboardReadImage,TResult? Function( BigInt token,  int? displayId,  bool excludeSelf,  int maxEdgePx,  BigInt maxBytes)?  captureScreenImage,TResult? Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)?  pickPhotoImage,TResult? Function( BigInt token,  int maxEdgePx,  BigInt maxBytes)?  captureCameraImage,TResult? Function( BigInt token,  String text,  bool concealed)?  clipboardWrite,TResult? Function( BigInt token,  String clipboardToken)?  clipboardClearIfToken,TResult? Function( BigInt token,  String url)?  openUrl,TResult? Function( BigInt token,  String authUrl,  String callbackScheme)?  openWebAuth,TResult? Function( BigInt token,  bool mutating)?  runHttpTask,TResult? Function( String reference)?  revealInFileManager,TResult? Function( StatusItemView? item)?  setStatusItem,TResult? Function()?  activateWindow,TResult? Function()?  hideWindow,TResult? Function()?  requestApplicationTermination,TResult? Function( BigInt atMs)?  wakeAt,}) {final _that = this;
switch (_that) {
case EffectView_PickOpenFile() when pickOpenFile != null:
return pickOpenFile(_that.token,_that.extensions);case EffectView_PickSaveFile() when pickSaveFile != null:
return pickSaveFile(_that.token,_that.suggestedName,_that.extensions);case EffectView_LocalIpcListen() when localIpcListen != null:
return localIpcListen(_that.token,_that.endpoint);case EffectView_LocalIpcStop() when localIpcStop != null:
return localIpcStop(_that.token,_that.endpoint);case EffectView_LocalIpcSend() when localIpcSend != null:
return localIpcSend(_that.token,_that.connectionId,_that.bytes);case EffectView_LocalIpcClose() when localIpcClose != null:
return localIpcClose(_that.token,_that.connectionId);case EffectView_CreateReference() when createReference != null:
return createReference(_that.token,_that.handle);case EffectView_ReleaseReference() when releaseReference != null:
return releaseReference(_that.reference);case EffectView_DiscardHandle() when discardHandle != null:
return discardHandle(_that.handle);case EffectView_ReadFile() when readFile != null:
return readFile(_that.token,_that.reference,_that.maxBytes);case EffectView_AtomicReplace() when atomicReplace != null:
return atomicReplace(_that.token,_that.reference,_that.bytes);case EffectView_WriteNewFile() when writeNewFile != null:
return writeNewFile(_that.token,_that.grant,_that.bytes);case EffectView_DiscardSaveGrant() when discardSaveGrant != null:
return discardSaveGrant(_that.grant);case EffectView_KeychainPut() when keychainPut != null:
return keychainPut(_that.token,_that.account,_that.policy,_that.bytes);case EffectView_KeychainGet() when keychainGet != null:
return keychainGet(_that.token,_that.account,_that.interactive);case EffectView_KeychainDelete() when keychainDelete != null:
return keychainDelete(_that.token,_that.account);case EffectView_KeychainList() when keychainList != null:
return keychainList(_that.token);case EffectView_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that.token);case EffectView_ClipboardReadImage() when clipboardReadImage != null:
return clipboardReadImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_CaptureScreenImage() when captureScreenImage != null:
return captureScreenImage(_that.token,_that.displayId,_that.excludeSelf,_that.maxEdgePx,_that.maxBytes);case EffectView_PickPhotoImage() when pickPhotoImage != null:
return pickPhotoImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_CaptureCameraImage() when captureCameraImage != null:
return captureCameraImage(_that.token,_that.maxEdgePx,_that.maxBytes);case EffectView_ClipboardWrite() when clipboardWrite != null:
return clipboardWrite(_that.token,_that.text,_that.concealed);case EffectView_ClipboardClearIfToken() when clipboardClearIfToken != null:
return clipboardClearIfToken(_that.token,_that.clipboardToken);case EffectView_OpenUrl() when openUrl != null:
return openUrl(_that.token,_that.url);case EffectView_OpenWebAuth() when openWebAuth != null:
return openWebAuth(_that.token,_that.authUrl,_that.callbackScheme);case EffectView_RunHttpTask() when runHttpTask != null:
return runHttpTask(_that.token,_that.mutating);case EffectView_RevealInFileManager() when revealInFileManager != null:
return revealInFileManager(_that.reference);case EffectView_SetStatusItem() when setStatusItem != null:
return setStatusItem(_that.item);case EffectView_ActivateWindow() when activateWindow != null:
return activateWindow();case EffectView_HideWindow() when hideWindow != null:
return hideWindow();case EffectView_RequestApplicationTermination() when requestApplicationTermination != null:
return requestApplicationTermination();case EffectView_WakeAt() when wakeAt != null:
return wakeAt(_that.atMs);case _:
  return null;

}
}

}

/// @nodoc


class EffectView_PickOpenFile extends EffectView {
  const EffectView_PickOpenFile({required this.token, required  List<String> extensions}): _extensions = extensions,super._();
  

 final  BigInt token;
 final  List<String> _extensions;
 List<String> get extensions {
  if (_extensions is EqualUnmodifiableListView) return _extensions;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_extensions);
}


/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_PickOpenFileCopyWith<EffectView_PickOpenFile> get copyWith => _$EffectView_PickOpenFileCopyWithImpl<EffectView_PickOpenFile>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_PickOpenFile&&(identical(other.token, token) || other.token == token)&&const DeepCollectionEquality().equals(other._extensions, _extensions));
}


@override
int get hashCode => Object.hash(runtimeType,token,const DeepCollectionEquality().hash(_extensions));

@override
String toString() {
  return 'EffectView.pickOpenFile(token: $token, extensions: $extensions)';
}


}

/// @nodoc
abstract mixin class $EffectView_PickOpenFileCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_PickOpenFileCopyWith(EffectView_PickOpenFile value, $Res Function(EffectView_PickOpenFile) _then) = _$EffectView_PickOpenFileCopyWithImpl;
@useResult
$Res call({
 BigInt token, List<String> extensions
});




}
/// @nodoc
class _$EffectView_PickOpenFileCopyWithImpl<$Res>
    implements $EffectView_PickOpenFileCopyWith<$Res> {
  _$EffectView_PickOpenFileCopyWithImpl(this._self, this._then);

  final EffectView_PickOpenFile _self;
  final $Res Function(EffectView_PickOpenFile) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? extensions = null,}) {
  return _then(EffectView_PickOpenFile(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,extensions: null == extensions ? _self._extensions : extensions // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}


}

/// @nodoc


class EffectView_PickSaveFile extends EffectView {
  const EffectView_PickSaveFile({required this.token, required this.suggestedName, required  List<String> extensions}): _extensions = extensions,super._();
  

 final  BigInt token;
 final  String suggestedName;
 final  List<String> _extensions;
 List<String> get extensions {
  if (_extensions is EqualUnmodifiableListView) return _extensions;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_extensions);
}


/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_PickSaveFileCopyWith<EffectView_PickSaveFile> get copyWith => _$EffectView_PickSaveFileCopyWithImpl<EffectView_PickSaveFile>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_PickSaveFile&&(identical(other.token, token) || other.token == token)&&(identical(other.suggestedName, suggestedName) || other.suggestedName == suggestedName)&&const DeepCollectionEquality().equals(other._extensions, _extensions));
}


@override
int get hashCode => Object.hash(runtimeType,token,suggestedName,const DeepCollectionEquality().hash(_extensions));

@override
String toString() {
  return 'EffectView.pickSaveFile(token: $token, suggestedName: $suggestedName, extensions: $extensions)';
}


}

/// @nodoc
abstract mixin class $EffectView_PickSaveFileCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_PickSaveFileCopyWith(EffectView_PickSaveFile value, $Res Function(EffectView_PickSaveFile) _then) = _$EffectView_PickSaveFileCopyWithImpl;
@useResult
$Res call({
 BigInt token, String suggestedName, List<String> extensions
});




}
/// @nodoc
class _$EffectView_PickSaveFileCopyWithImpl<$Res>
    implements $EffectView_PickSaveFileCopyWith<$Res> {
  _$EffectView_PickSaveFileCopyWithImpl(this._self, this._then);

  final EffectView_PickSaveFile _self;
  final $Res Function(EffectView_PickSaveFile) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? suggestedName = null,Object? extensions = null,}) {
  return _then(EffectView_PickSaveFile(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,suggestedName: null == suggestedName ? _self.suggestedName : suggestedName // ignore: cast_nullable_to_non_nullable
as String,extensions: null == extensions ? _self._extensions : extensions // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}


}

/// @nodoc


class EffectView_LocalIpcListen extends EffectView {
  const EffectView_LocalIpcListen({required this.token, required this.endpoint}): super._();
  

 final  BigInt token;
 final  String endpoint;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_LocalIpcListenCopyWith<EffectView_LocalIpcListen> get copyWith => _$EffectView_LocalIpcListenCopyWithImpl<EffectView_LocalIpcListen>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_LocalIpcListen&&(identical(other.token, token) || other.token == token)&&(identical(other.endpoint, endpoint) || other.endpoint == endpoint));
}


@override
int get hashCode => Object.hash(runtimeType,token,endpoint);

@override
String toString() {
  return 'EffectView.localIpcListen(token: $token, endpoint: $endpoint)';
}


}

/// @nodoc
abstract mixin class $EffectView_LocalIpcListenCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_LocalIpcListenCopyWith(EffectView_LocalIpcListen value, $Res Function(EffectView_LocalIpcListen) _then) = _$EffectView_LocalIpcListenCopyWithImpl;
@useResult
$Res call({
 BigInt token, String endpoint
});




}
/// @nodoc
class _$EffectView_LocalIpcListenCopyWithImpl<$Res>
    implements $EffectView_LocalIpcListenCopyWith<$Res> {
  _$EffectView_LocalIpcListenCopyWithImpl(this._self, this._then);

  final EffectView_LocalIpcListen _self;
  final $Res Function(EffectView_LocalIpcListen) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? endpoint = null,}) {
  return _then(EffectView_LocalIpcListen(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,endpoint: null == endpoint ? _self.endpoint : endpoint // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_LocalIpcStop extends EffectView {
  const EffectView_LocalIpcStop({required this.token, required this.endpoint}): super._();
  

 final  BigInt token;
 final  String endpoint;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_LocalIpcStopCopyWith<EffectView_LocalIpcStop> get copyWith => _$EffectView_LocalIpcStopCopyWithImpl<EffectView_LocalIpcStop>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_LocalIpcStop&&(identical(other.token, token) || other.token == token)&&(identical(other.endpoint, endpoint) || other.endpoint == endpoint));
}


@override
int get hashCode => Object.hash(runtimeType,token,endpoint);

@override
String toString() {
  return 'EffectView.localIpcStop(token: $token, endpoint: $endpoint)';
}


}

/// @nodoc
abstract mixin class $EffectView_LocalIpcStopCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_LocalIpcStopCopyWith(EffectView_LocalIpcStop value, $Res Function(EffectView_LocalIpcStop) _then) = _$EffectView_LocalIpcStopCopyWithImpl;
@useResult
$Res call({
 BigInt token, String endpoint
});




}
/// @nodoc
class _$EffectView_LocalIpcStopCopyWithImpl<$Res>
    implements $EffectView_LocalIpcStopCopyWith<$Res> {
  _$EffectView_LocalIpcStopCopyWithImpl(this._self, this._then);

  final EffectView_LocalIpcStop _self;
  final $Res Function(EffectView_LocalIpcStop) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? endpoint = null,}) {
  return _then(EffectView_LocalIpcStop(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,endpoint: null == endpoint ? _self.endpoint : endpoint // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_LocalIpcSend extends EffectView {
  const EffectView_LocalIpcSend({required this.token, required this.connectionId, required this.bytes}): super._();
  

 final  BigInt token;
 final  String connectionId;
 final  Uint8List bytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_LocalIpcSendCopyWith<EffectView_LocalIpcSend> get copyWith => _$EffectView_LocalIpcSendCopyWithImpl<EffectView_LocalIpcSend>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_LocalIpcSend&&(identical(other.token, token) || other.token == token)&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId)&&const DeepCollectionEquality().equals(other.bytes, bytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,connectionId,const DeepCollectionEquality().hash(bytes));

@override
String toString() {
  return 'EffectView.localIpcSend(token: $token, connectionId: $connectionId, bytes: $bytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_LocalIpcSendCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_LocalIpcSendCopyWith(EffectView_LocalIpcSend value, $Res Function(EffectView_LocalIpcSend) _then) = _$EffectView_LocalIpcSendCopyWithImpl;
@useResult
$Res call({
 BigInt token, String connectionId, Uint8List bytes
});




}
/// @nodoc
class _$EffectView_LocalIpcSendCopyWithImpl<$Res>
    implements $EffectView_LocalIpcSendCopyWith<$Res> {
  _$EffectView_LocalIpcSendCopyWithImpl(this._self, this._then);

  final EffectView_LocalIpcSend _self;
  final $Res Function(EffectView_LocalIpcSend) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? connectionId = null,Object? bytes = null,}) {
  return _then(EffectView_LocalIpcSend(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,connectionId: null == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String,bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

/// @nodoc


class EffectView_LocalIpcClose extends EffectView {
  const EffectView_LocalIpcClose({required this.token, required this.connectionId}): super._();
  

 final  BigInt token;
 final  String connectionId;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_LocalIpcCloseCopyWith<EffectView_LocalIpcClose> get copyWith => _$EffectView_LocalIpcCloseCopyWithImpl<EffectView_LocalIpcClose>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_LocalIpcClose&&(identical(other.token, token) || other.token == token)&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId));
}


@override
int get hashCode => Object.hash(runtimeType,token,connectionId);

@override
String toString() {
  return 'EffectView.localIpcClose(token: $token, connectionId: $connectionId)';
}


}

/// @nodoc
abstract mixin class $EffectView_LocalIpcCloseCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_LocalIpcCloseCopyWith(EffectView_LocalIpcClose value, $Res Function(EffectView_LocalIpcClose) _then) = _$EffectView_LocalIpcCloseCopyWithImpl;
@useResult
$Res call({
 BigInt token, String connectionId
});




}
/// @nodoc
class _$EffectView_LocalIpcCloseCopyWithImpl<$Res>
    implements $EffectView_LocalIpcCloseCopyWith<$Res> {
  _$EffectView_LocalIpcCloseCopyWithImpl(this._self, this._then);

  final EffectView_LocalIpcClose _self;
  final $Res Function(EffectView_LocalIpcClose) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? connectionId = null,}) {
  return _then(EffectView_LocalIpcClose(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,connectionId: null == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_CreateReference extends EffectView {
  const EffectView_CreateReference({required this.token, required this.handle}): super._();
  

 final  BigInt token;
 final  String handle;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_CreateReferenceCopyWith<EffectView_CreateReference> get copyWith => _$EffectView_CreateReferenceCopyWithImpl<EffectView_CreateReference>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_CreateReference&&(identical(other.token, token) || other.token == token)&&(identical(other.handle, handle) || other.handle == handle));
}


@override
int get hashCode => Object.hash(runtimeType,token,handle);

@override
String toString() {
  return 'EffectView.createReference(token: $token, handle: $handle)';
}


}

/// @nodoc
abstract mixin class $EffectView_CreateReferenceCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_CreateReferenceCopyWith(EffectView_CreateReference value, $Res Function(EffectView_CreateReference) _then) = _$EffectView_CreateReferenceCopyWithImpl;
@useResult
$Res call({
 BigInt token, String handle
});




}
/// @nodoc
class _$EffectView_CreateReferenceCopyWithImpl<$Res>
    implements $EffectView_CreateReferenceCopyWith<$Res> {
  _$EffectView_CreateReferenceCopyWithImpl(this._self, this._then);

  final EffectView_CreateReference _self;
  final $Res Function(EffectView_CreateReference) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? handle = null,}) {
  return _then(EffectView_CreateReference(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,handle: null == handle ? _self.handle : handle // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_ReleaseReference extends EffectView {
  const EffectView_ReleaseReference({required this.reference}): super._();
  

 final  String reference;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_ReleaseReferenceCopyWith<EffectView_ReleaseReference> get copyWith => _$EffectView_ReleaseReferenceCopyWithImpl<EffectView_ReleaseReference>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_ReleaseReference&&(identical(other.reference, reference) || other.reference == reference));
}


@override
int get hashCode => Object.hash(runtimeType,reference);

@override
String toString() {
  return 'EffectView.releaseReference(reference: $reference)';
}


}

/// @nodoc
abstract mixin class $EffectView_ReleaseReferenceCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_ReleaseReferenceCopyWith(EffectView_ReleaseReference value, $Res Function(EffectView_ReleaseReference) _then) = _$EffectView_ReleaseReferenceCopyWithImpl;
@useResult
$Res call({
 String reference
});




}
/// @nodoc
class _$EffectView_ReleaseReferenceCopyWithImpl<$Res>
    implements $EffectView_ReleaseReferenceCopyWith<$Res> {
  _$EffectView_ReleaseReferenceCopyWithImpl(this._self, this._then);

  final EffectView_ReleaseReference _self;
  final $Res Function(EffectView_ReleaseReference) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reference = null,}) {
  return _then(EffectView_ReleaseReference(
reference: null == reference ? _self.reference : reference // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_DiscardHandle extends EffectView {
  const EffectView_DiscardHandle({required this.handle}): super._();
  

 final  String handle;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_DiscardHandleCopyWith<EffectView_DiscardHandle> get copyWith => _$EffectView_DiscardHandleCopyWithImpl<EffectView_DiscardHandle>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_DiscardHandle&&(identical(other.handle, handle) || other.handle == handle));
}


@override
int get hashCode => Object.hash(runtimeType,handle);

@override
String toString() {
  return 'EffectView.discardHandle(handle: $handle)';
}


}

/// @nodoc
abstract mixin class $EffectView_DiscardHandleCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_DiscardHandleCopyWith(EffectView_DiscardHandle value, $Res Function(EffectView_DiscardHandle) _then) = _$EffectView_DiscardHandleCopyWithImpl;
@useResult
$Res call({
 String handle
});




}
/// @nodoc
class _$EffectView_DiscardHandleCopyWithImpl<$Res>
    implements $EffectView_DiscardHandleCopyWith<$Res> {
  _$EffectView_DiscardHandleCopyWithImpl(this._self, this._then);

  final EffectView_DiscardHandle _self;
  final $Res Function(EffectView_DiscardHandle) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? handle = null,}) {
  return _then(EffectView_DiscardHandle(
handle: null == handle ? _self.handle : handle // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_ReadFile extends EffectView {
  const EffectView_ReadFile({required this.token, required this.reference, required this.maxBytes}): super._();
  

 final  BigInt token;
 final  String reference;
 final  BigInt maxBytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_ReadFileCopyWith<EffectView_ReadFile> get copyWith => _$EffectView_ReadFileCopyWithImpl<EffectView_ReadFile>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_ReadFile&&(identical(other.token, token) || other.token == token)&&(identical(other.reference, reference) || other.reference == reference)&&(identical(other.maxBytes, maxBytes) || other.maxBytes == maxBytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,reference,maxBytes);

@override
String toString() {
  return 'EffectView.readFile(token: $token, reference: $reference, maxBytes: $maxBytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_ReadFileCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_ReadFileCopyWith(EffectView_ReadFile value, $Res Function(EffectView_ReadFile) _then) = _$EffectView_ReadFileCopyWithImpl;
@useResult
$Res call({
 BigInt token, String reference, BigInt maxBytes
});




}
/// @nodoc
class _$EffectView_ReadFileCopyWithImpl<$Res>
    implements $EffectView_ReadFileCopyWith<$Res> {
  _$EffectView_ReadFileCopyWithImpl(this._self, this._then);

  final EffectView_ReadFile _self;
  final $Res Function(EffectView_ReadFile) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? reference = null,Object? maxBytes = null,}) {
  return _then(EffectView_ReadFile(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,reference: null == reference ? _self.reference : reference // ignore: cast_nullable_to_non_nullable
as String,maxBytes: null == maxBytes ? _self.maxBytes : maxBytes // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class EffectView_AtomicReplace extends EffectView {
  const EffectView_AtomicReplace({required this.token, required this.reference, required this.bytes}): super._();
  

 final  BigInt token;
 final  String reference;
 final  Uint8List bytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_AtomicReplaceCopyWith<EffectView_AtomicReplace> get copyWith => _$EffectView_AtomicReplaceCopyWithImpl<EffectView_AtomicReplace>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_AtomicReplace&&(identical(other.token, token) || other.token == token)&&(identical(other.reference, reference) || other.reference == reference)&&const DeepCollectionEquality().equals(other.bytes, bytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,reference,const DeepCollectionEquality().hash(bytes));

@override
String toString() {
  return 'EffectView.atomicReplace(token: $token, reference: $reference, bytes: $bytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_AtomicReplaceCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_AtomicReplaceCopyWith(EffectView_AtomicReplace value, $Res Function(EffectView_AtomicReplace) _then) = _$EffectView_AtomicReplaceCopyWithImpl;
@useResult
$Res call({
 BigInt token, String reference, Uint8List bytes
});




}
/// @nodoc
class _$EffectView_AtomicReplaceCopyWithImpl<$Res>
    implements $EffectView_AtomicReplaceCopyWith<$Res> {
  _$EffectView_AtomicReplaceCopyWithImpl(this._self, this._then);

  final EffectView_AtomicReplace _self;
  final $Res Function(EffectView_AtomicReplace) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? reference = null,Object? bytes = null,}) {
  return _then(EffectView_AtomicReplace(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,reference: null == reference ? _self.reference : reference // ignore: cast_nullable_to_non_nullable
as String,bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

/// @nodoc


class EffectView_WriteNewFile extends EffectView {
  const EffectView_WriteNewFile({required this.token, required this.grant, required this.bytes}): super._();
  

 final  BigInt token;
 final  String grant;
 final  Uint8List bytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_WriteNewFileCopyWith<EffectView_WriteNewFile> get copyWith => _$EffectView_WriteNewFileCopyWithImpl<EffectView_WriteNewFile>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_WriteNewFile&&(identical(other.token, token) || other.token == token)&&(identical(other.grant, grant) || other.grant == grant)&&const DeepCollectionEquality().equals(other.bytes, bytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,grant,const DeepCollectionEquality().hash(bytes));

@override
String toString() {
  return 'EffectView.writeNewFile(token: $token, grant: $grant, bytes: $bytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_WriteNewFileCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_WriteNewFileCopyWith(EffectView_WriteNewFile value, $Res Function(EffectView_WriteNewFile) _then) = _$EffectView_WriteNewFileCopyWithImpl;
@useResult
$Res call({
 BigInt token, String grant, Uint8List bytes
});




}
/// @nodoc
class _$EffectView_WriteNewFileCopyWithImpl<$Res>
    implements $EffectView_WriteNewFileCopyWith<$Res> {
  _$EffectView_WriteNewFileCopyWithImpl(this._self, this._then);

  final EffectView_WriteNewFile _self;
  final $Res Function(EffectView_WriteNewFile) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? grant = null,Object? bytes = null,}) {
  return _then(EffectView_WriteNewFile(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,grant: null == grant ? _self.grant : grant // ignore: cast_nullable_to_non_nullable
as String,bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

/// @nodoc


class EffectView_DiscardSaveGrant extends EffectView {
  const EffectView_DiscardSaveGrant({required this.grant}): super._();
  

 final  String grant;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_DiscardSaveGrantCopyWith<EffectView_DiscardSaveGrant> get copyWith => _$EffectView_DiscardSaveGrantCopyWithImpl<EffectView_DiscardSaveGrant>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_DiscardSaveGrant&&(identical(other.grant, grant) || other.grant == grant));
}


@override
int get hashCode => Object.hash(runtimeType,grant);

@override
String toString() {
  return 'EffectView.discardSaveGrant(grant: $grant)';
}


}

/// @nodoc
abstract mixin class $EffectView_DiscardSaveGrantCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_DiscardSaveGrantCopyWith(EffectView_DiscardSaveGrant value, $Res Function(EffectView_DiscardSaveGrant) _then) = _$EffectView_DiscardSaveGrantCopyWithImpl;
@useResult
$Res call({
 String grant
});




}
/// @nodoc
class _$EffectView_DiscardSaveGrantCopyWithImpl<$Res>
    implements $EffectView_DiscardSaveGrantCopyWith<$Res> {
  _$EffectView_DiscardSaveGrantCopyWithImpl(this._self, this._then);

  final EffectView_DiscardSaveGrant _self;
  final $Res Function(EffectView_DiscardSaveGrant) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? grant = null,}) {
  return _then(EffectView_DiscardSaveGrant(
grant: null == grant ? _self.grant : grant // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_KeychainPut extends EffectView {
  const EffectView_KeychainPut({required this.token, required this.account, required this.policy, required this.bytes}): super._();
  

 final  BigInt token;
 final  String account;
 final  String policy;
 final  Uint8List bytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_KeychainPutCopyWith<EffectView_KeychainPut> get copyWith => _$EffectView_KeychainPutCopyWithImpl<EffectView_KeychainPut>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_KeychainPut&&(identical(other.token, token) || other.token == token)&&(identical(other.account, account) || other.account == account)&&(identical(other.policy, policy) || other.policy == policy)&&const DeepCollectionEquality().equals(other.bytes, bytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,account,policy,const DeepCollectionEquality().hash(bytes));

@override
String toString() {
  return 'EffectView.keychainPut(token: $token, account: $account, policy: $policy, bytes: $bytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_KeychainPutCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_KeychainPutCopyWith(EffectView_KeychainPut value, $Res Function(EffectView_KeychainPut) _then) = _$EffectView_KeychainPutCopyWithImpl;
@useResult
$Res call({
 BigInt token, String account, String policy, Uint8List bytes
});




}
/// @nodoc
class _$EffectView_KeychainPutCopyWithImpl<$Res>
    implements $EffectView_KeychainPutCopyWith<$Res> {
  _$EffectView_KeychainPutCopyWithImpl(this._self, this._then);

  final EffectView_KeychainPut _self;
  final $Res Function(EffectView_KeychainPut) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? account = null,Object? policy = null,Object? bytes = null,}) {
  return _then(EffectView_KeychainPut(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,account: null == account ? _self.account : account // ignore: cast_nullable_to_non_nullable
as String,policy: null == policy ? _self.policy : policy // ignore: cast_nullable_to_non_nullable
as String,bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

/// @nodoc


class EffectView_KeychainGet extends EffectView {
  const EffectView_KeychainGet({required this.token, required this.account, required this.interactive}): super._();
  

 final  BigInt token;
 final  String account;
 final  bool interactive;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_KeychainGetCopyWith<EffectView_KeychainGet> get copyWith => _$EffectView_KeychainGetCopyWithImpl<EffectView_KeychainGet>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_KeychainGet&&(identical(other.token, token) || other.token == token)&&(identical(other.account, account) || other.account == account)&&(identical(other.interactive, interactive) || other.interactive == interactive));
}


@override
int get hashCode => Object.hash(runtimeType,token,account,interactive);

@override
String toString() {
  return 'EffectView.keychainGet(token: $token, account: $account, interactive: $interactive)';
}


}

/// @nodoc
abstract mixin class $EffectView_KeychainGetCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_KeychainGetCopyWith(EffectView_KeychainGet value, $Res Function(EffectView_KeychainGet) _then) = _$EffectView_KeychainGetCopyWithImpl;
@useResult
$Res call({
 BigInt token, String account, bool interactive
});




}
/// @nodoc
class _$EffectView_KeychainGetCopyWithImpl<$Res>
    implements $EffectView_KeychainGetCopyWith<$Res> {
  _$EffectView_KeychainGetCopyWithImpl(this._self, this._then);

  final EffectView_KeychainGet _self;
  final $Res Function(EffectView_KeychainGet) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? account = null,Object? interactive = null,}) {
  return _then(EffectView_KeychainGet(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,account: null == account ? _self.account : account // ignore: cast_nullable_to_non_nullable
as String,interactive: null == interactive ? _self.interactive : interactive // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class EffectView_KeychainDelete extends EffectView {
  const EffectView_KeychainDelete({required this.token, required this.account}): super._();
  

 final  BigInt token;
 final  String account;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_KeychainDeleteCopyWith<EffectView_KeychainDelete> get copyWith => _$EffectView_KeychainDeleteCopyWithImpl<EffectView_KeychainDelete>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_KeychainDelete&&(identical(other.token, token) || other.token == token)&&(identical(other.account, account) || other.account == account));
}


@override
int get hashCode => Object.hash(runtimeType,token,account);

@override
String toString() {
  return 'EffectView.keychainDelete(token: $token, account: $account)';
}


}

/// @nodoc
abstract mixin class $EffectView_KeychainDeleteCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_KeychainDeleteCopyWith(EffectView_KeychainDelete value, $Res Function(EffectView_KeychainDelete) _then) = _$EffectView_KeychainDeleteCopyWithImpl;
@useResult
$Res call({
 BigInt token, String account
});




}
/// @nodoc
class _$EffectView_KeychainDeleteCopyWithImpl<$Res>
    implements $EffectView_KeychainDeleteCopyWith<$Res> {
  _$EffectView_KeychainDeleteCopyWithImpl(this._self, this._then);

  final EffectView_KeychainDelete _self;
  final $Res Function(EffectView_KeychainDelete) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? account = null,}) {
  return _then(EffectView_KeychainDelete(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,account: null == account ? _self.account : account // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_KeychainList extends EffectView {
  const EffectView_KeychainList({required this.token}): super._();
  

 final  BigInt token;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_KeychainListCopyWith<EffectView_KeychainList> get copyWith => _$EffectView_KeychainListCopyWithImpl<EffectView_KeychainList>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_KeychainList&&(identical(other.token, token) || other.token == token));
}


@override
int get hashCode => Object.hash(runtimeType,token);

@override
String toString() {
  return 'EffectView.keychainList(token: $token)';
}


}

/// @nodoc
abstract mixin class $EffectView_KeychainListCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_KeychainListCopyWith(EffectView_KeychainList value, $Res Function(EffectView_KeychainList) _then) = _$EffectView_KeychainListCopyWithImpl;
@useResult
$Res call({
 BigInt token
});




}
/// @nodoc
class _$EffectView_KeychainListCopyWithImpl<$Res>
    implements $EffectView_KeychainListCopyWith<$Res> {
  _$EffectView_KeychainListCopyWithImpl(this._self, this._then);

  final EffectView_KeychainList _self;
  final $Res Function(EffectView_KeychainList) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,}) {
  return _then(EffectView_KeychainList(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class EffectView_BiometricCapability extends EffectView {
  const EffectView_BiometricCapability({required this.token}): super._();
  

 final  BigInt token;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_BiometricCapabilityCopyWith<EffectView_BiometricCapability> get copyWith => _$EffectView_BiometricCapabilityCopyWithImpl<EffectView_BiometricCapability>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_BiometricCapability&&(identical(other.token, token) || other.token == token));
}


@override
int get hashCode => Object.hash(runtimeType,token);

@override
String toString() {
  return 'EffectView.biometricCapability(token: $token)';
}


}

/// @nodoc
abstract mixin class $EffectView_BiometricCapabilityCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_BiometricCapabilityCopyWith(EffectView_BiometricCapability value, $Res Function(EffectView_BiometricCapability) _then) = _$EffectView_BiometricCapabilityCopyWithImpl;
@useResult
$Res call({
 BigInt token
});




}
/// @nodoc
class _$EffectView_BiometricCapabilityCopyWithImpl<$Res>
    implements $EffectView_BiometricCapabilityCopyWith<$Res> {
  _$EffectView_BiometricCapabilityCopyWithImpl(this._self, this._then);

  final EffectView_BiometricCapability _self;
  final $Res Function(EffectView_BiometricCapability) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,}) {
  return _then(EffectView_BiometricCapability(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class EffectView_ClipboardReadImage extends EffectView {
  const EffectView_ClipboardReadImage({required this.token, required this.maxEdgePx, required this.maxBytes}): super._();
  

 final  BigInt token;
 final  int maxEdgePx;
 final  BigInt maxBytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_ClipboardReadImageCopyWith<EffectView_ClipboardReadImage> get copyWith => _$EffectView_ClipboardReadImageCopyWithImpl<EffectView_ClipboardReadImage>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_ClipboardReadImage&&(identical(other.token, token) || other.token == token)&&(identical(other.maxEdgePx, maxEdgePx) || other.maxEdgePx == maxEdgePx)&&(identical(other.maxBytes, maxBytes) || other.maxBytes == maxBytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,maxEdgePx,maxBytes);

@override
String toString() {
  return 'EffectView.clipboardReadImage(token: $token, maxEdgePx: $maxEdgePx, maxBytes: $maxBytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_ClipboardReadImageCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_ClipboardReadImageCopyWith(EffectView_ClipboardReadImage value, $Res Function(EffectView_ClipboardReadImage) _then) = _$EffectView_ClipboardReadImageCopyWithImpl;
@useResult
$Res call({
 BigInt token, int maxEdgePx, BigInt maxBytes
});




}
/// @nodoc
class _$EffectView_ClipboardReadImageCopyWithImpl<$Res>
    implements $EffectView_ClipboardReadImageCopyWith<$Res> {
  _$EffectView_ClipboardReadImageCopyWithImpl(this._self, this._then);

  final EffectView_ClipboardReadImage _self;
  final $Res Function(EffectView_ClipboardReadImage) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? maxEdgePx = null,Object? maxBytes = null,}) {
  return _then(EffectView_ClipboardReadImage(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,maxEdgePx: null == maxEdgePx ? _self.maxEdgePx : maxEdgePx // ignore: cast_nullable_to_non_nullable
as int,maxBytes: null == maxBytes ? _self.maxBytes : maxBytes // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class EffectView_CaptureScreenImage extends EffectView {
  const EffectView_CaptureScreenImage({required this.token, this.displayId, required this.excludeSelf, required this.maxEdgePx, required this.maxBytes}): super._();
  

 final  BigInt token;
 final  int? displayId;
 final  bool excludeSelf;
 final  int maxEdgePx;
 final  BigInt maxBytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_CaptureScreenImageCopyWith<EffectView_CaptureScreenImage> get copyWith => _$EffectView_CaptureScreenImageCopyWithImpl<EffectView_CaptureScreenImage>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_CaptureScreenImage&&(identical(other.token, token) || other.token == token)&&(identical(other.displayId, displayId) || other.displayId == displayId)&&(identical(other.excludeSelf, excludeSelf) || other.excludeSelf == excludeSelf)&&(identical(other.maxEdgePx, maxEdgePx) || other.maxEdgePx == maxEdgePx)&&(identical(other.maxBytes, maxBytes) || other.maxBytes == maxBytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,displayId,excludeSelf,maxEdgePx,maxBytes);

@override
String toString() {
  return 'EffectView.captureScreenImage(token: $token, displayId: $displayId, excludeSelf: $excludeSelf, maxEdgePx: $maxEdgePx, maxBytes: $maxBytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_CaptureScreenImageCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_CaptureScreenImageCopyWith(EffectView_CaptureScreenImage value, $Res Function(EffectView_CaptureScreenImage) _then) = _$EffectView_CaptureScreenImageCopyWithImpl;
@useResult
$Res call({
 BigInt token, int? displayId, bool excludeSelf, int maxEdgePx, BigInt maxBytes
});




}
/// @nodoc
class _$EffectView_CaptureScreenImageCopyWithImpl<$Res>
    implements $EffectView_CaptureScreenImageCopyWith<$Res> {
  _$EffectView_CaptureScreenImageCopyWithImpl(this._self, this._then);

  final EffectView_CaptureScreenImage _self;
  final $Res Function(EffectView_CaptureScreenImage) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? displayId = freezed,Object? excludeSelf = null,Object? maxEdgePx = null,Object? maxBytes = null,}) {
  return _then(EffectView_CaptureScreenImage(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,displayId: freezed == displayId ? _self.displayId : displayId // ignore: cast_nullable_to_non_nullable
as int?,excludeSelf: null == excludeSelf ? _self.excludeSelf : excludeSelf // ignore: cast_nullable_to_non_nullable
as bool,maxEdgePx: null == maxEdgePx ? _self.maxEdgePx : maxEdgePx // ignore: cast_nullable_to_non_nullable
as int,maxBytes: null == maxBytes ? _self.maxBytes : maxBytes // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class EffectView_PickPhotoImage extends EffectView {
  const EffectView_PickPhotoImage({required this.token, required this.maxEdgePx, required this.maxBytes}): super._();
  

 final  BigInt token;
 final  int maxEdgePx;
 final  BigInt maxBytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_PickPhotoImageCopyWith<EffectView_PickPhotoImage> get copyWith => _$EffectView_PickPhotoImageCopyWithImpl<EffectView_PickPhotoImage>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_PickPhotoImage&&(identical(other.token, token) || other.token == token)&&(identical(other.maxEdgePx, maxEdgePx) || other.maxEdgePx == maxEdgePx)&&(identical(other.maxBytes, maxBytes) || other.maxBytes == maxBytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,maxEdgePx,maxBytes);

@override
String toString() {
  return 'EffectView.pickPhotoImage(token: $token, maxEdgePx: $maxEdgePx, maxBytes: $maxBytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_PickPhotoImageCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_PickPhotoImageCopyWith(EffectView_PickPhotoImage value, $Res Function(EffectView_PickPhotoImage) _then) = _$EffectView_PickPhotoImageCopyWithImpl;
@useResult
$Res call({
 BigInt token, int maxEdgePx, BigInt maxBytes
});




}
/// @nodoc
class _$EffectView_PickPhotoImageCopyWithImpl<$Res>
    implements $EffectView_PickPhotoImageCopyWith<$Res> {
  _$EffectView_PickPhotoImageCopyWithImpl(this._self, this._then);

  final EffectView_PickPhotoImage _self;
  final $Res Function(EffectView_PickPhotoImage) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? maxEdgePx = null,Object? maxBytes = null,}) {
  return _then(EffectView_PickPhotoImage(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,maxEdgePx: null == maxEdgePx ? _self.maxEdgePx : maxEdgePx // ignore: cast_nullable_to_non_nullable
as int,maxBytes: null == maxBytes ? _self.maxBytes : maxBytes // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class EffectView_CaptureCameraImage extends EffectView {
  const EffectView_CaptureCameraImage({required this.token, required this.maxEdgePx, required this.maxBytes}): super._();
  

 final  BigInt token;
 final  int maxEdgePx;
 final  BigInt maxBytes;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_CaptureCameraImageCopyWith<EffectView_CaptureCameraImage> get copyWith => _$EffectView_CaptureCameraImageCopyWithImpl<EffectView_CaptureCameraImage>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_CaptureCameraImage&&(identical(other.token, token) || other.token == token)&&(identical(other.maxEdgePx, maxEdgePx) || other.maxEdgePx == maxEdgePx)&&(identical(other.maxBytes, maxBytes) || other.maxBytes == maxBytes));
}


@override
int get hashCode => Object.hash(runtimeType,token,maxEdgePx,maxBytes);

@override
String toString() {
  return 'EffectView.captureCameraImage(token: $token, maxEdgePx: $maxEdgePx, maxBytes: $maxBytes)';
}


}

/// @nodoc
abstract mixin class $EffectView_CaptureCameraImageCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_CaptureCameraImageCopyWith(EffectView_CaptureCameraImage value, $Res Function(EffectView_CaptureCameraImage) _then) = _$EffectView_CaptureCameraImageCopyWithImpl;
@useResult
$Res call({
 BigInt token, int maxEdgePx, BigInt maxBytes
});




}
/// @nodoc
class _$EffectView_CaptureCameraImageCopyWithImpl<$Res>
    implements $EffectView_CaptureCameraImageCopyWith<$Res> {
  _$EffectView_CaptureCameraImageCopyWithImpl(this._self, this._then);

  final EffectView_CaptureCameraImage _self;
  final $Res Function(EffectView_CaptureCameraImage) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? maxEdgePx = null,Object? maxBytes = null,}) {
  return _then(EffectView_CaptureCameraImage(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,maxEdgePx: null == maxEdgePx ? _self.maxEdgePx : maxEdgePx // ignore: cast_nullable_to_non_nullable
as int,maxBytes: null == maxBytes ? _self.maxBytes : maxBytes // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class EffectView_ClipboardWrite extends EffectView {
  const EffectView_ClipboardWrite({required this.token, required this.text, required this.concealed}): super._();
  

 final  BigInt token;
 final  String text;
 final  bool concealed;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_ClipboardWriteCopyWith<EffectView_ClipboardWrite> get copyWith => _$EffectView_ClipboardWriteCopyWithImpl<EffectView_ClipboardWrite>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_ClipboardWrite&&(identical(other.token, token) || other.token == token)&&(identical(other.text, text) || other.text == text)&&(identical(other.concealed, concealed) || other.concealed == concealed));
}


@override
int get hashCode => Object.hash(runtimeType,token,text,concealed);

@override
String toString() {
  return 'EffectView.clipboardWrite(token: $token, text: $text, concealed: $concealed)';
}


}

/// @nodoc
abstract mixin class $EffectView_ClipboardWriteCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_ClipboardWriteCopyWith(EffectView_ClipboardWrite value, $Res Function(EffectView_ClipboardWrite) _then) = _$EffectView_ClipboardWriteCopyWithImpl;
@useResult
$Res call({
 BigInt token, String text, bool concealed
});




}
/// @nodoc
class _$EffectView_ClipboardWriteCopyWithImpl<$Res>
    implements $EffectView_ClipboardWriteCopyWith<$Res> {
  _$EffectView_ClipboardWriteCopyWithImpl(this._self, this._then);

  final EffectView_ClipboardWrite _self;
  final $Res Function(EffectView_ClipboardWrite) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? text = null,Object? concealed = null,}) {
  return _then(EffectView_ClipboardWrite(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,text: null == text ? _self.text : text // ignore: cast_nullable_to_non_nullable
as String,concealed: null == concealed ? _self.concealed : concealed // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class EffectView_ClipboardClearIfToken extends EffectView {
  const EffectView_ClipboardClearIfToken({required this.token, required this.clipboardToken}): super._();
  

 final  BigInt token;
 final  String clipboardToken;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_ClipboardClearIfTokenCopyWith<EffectView_ClipboardClearIfToken> get copyWith => _$EffectView_ClipboardClearIfTokenCopyWithImpl<EffectView_ClipboardClearIfToken>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_ClipboardClearIfToken&&(identical(other.token, token) || other.token == token)&&(identical(other.clipboardToken, clipboardToken) || other.clipboardToken == clipboardToken));
}


@override
int get hashCode => Object.hash(runtimeType,token,clipboardToken);

@override
String toString() {
  return 'EffectView.clipboardClearIfToken(token: $token, clipboardToken: $clipboardToken)';
}


}

/// @nodoc
abstract mixin class $EffectView_ClipboardClearIfTokenCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_ClipboardClearIfTokenCopyWith(EffectView_ClipboardClearIfToken value, $Res Function(EffectView_ClipboardClearIfToken) _then) = _$EffectView_ClipboardClearIfTokenCopyWithImpl;
@useResult
$Res call({
 BigInt token, String clipboardToken
});




}
/// @nodoc
class _$EffectView_ClipboardClearIfTokenCopyWithImpl<$Res>
    implements $EffectView_ClipboardClearIfTokenCopyWith<$Res> {
  _$EffectView_ClipboardClearIfTokenCopyWithImpl(this._self, this._then);

  final EffectView_ClipboardClearIfToken _self;
  final $Res Function(EffectView_ClipboardClearIfToken) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? clipboardToken = null,}) {
  return _then(EffectView_ClipboardClearIfToken(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,clipboardToken: null == clipboardToken ? _self.clipboardToken : clipboardToken // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_OpenUrl extends EffectView {
  const EffectView_OpenUrl({required this.token, required this.url}): super._();
  

 final  BigInt token;
 final  String url;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_OpenUrlCopyWith<EffectView_OpenUrl> get copyWith => _$EffectView_OpenUrlCopyWithImpl<EffectView_OpenUrl>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_OpenUrl&&(identical(other.token, token) || other.token == token)&&(identical(other.url, url) || other.url == url));
}


@override
int get hashCode => Object.hash(runtimeType,token,url);

@override
String toString() {
  return 'EffectView.openUrl(token: $token, url: $url)';
}


}

/// @nodoc
abstract mixin class $EffectView_OpenUrlCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_OpenUrlCopyWith(EffectView_OpenUrl value, $Res Function(EffectView_OpenUrl) _then) = _$EffectView_OpenUrlCopyWithImpl;
@useResult
$Res call({
 BigInt token, String url
});




}
/// @nodoc
class _$EffectView_OpenUrlCopyWithImpl<$Res>
    implements $EffectView_OpenUrlCopyWith<$Res> {
  _$EffectView_OpenUrlCopyWithImpl(this._self, this._then);

  final EffectView_OpenUrl _self;
  final $Res Function(EffectView_OpenUrl) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? url = null,}) {
  return _then(EffectView_OpenUrl(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_OpenWebAuth extends EffectView {
  const EffectView_OpenWebAuth({required this.token, required this.authUrl, required this.callbackScheme}): super._();
  

 final  BigInt token;
 final  String authUrl;
 final  String callbackScheme;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_OpenWebAuthCopyWith<EffectView_OpenWebAuth> get copyWith => _$EffectView_OpenWebAuthCopyWithImpl<EffectView_OpenWebAuth>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_OpenWebAuth&&(identical(other.token, token) || other.token == token)&&(identical(other.authUrl, authUrl) || other.authUrl == authUrl)&&(identical(other.callbackScheme, callbackScheme) || other.callbackScheme == callbackScheme));
}


@override
int get hashCode => Object.hash(runtimeType,token,authUrl,callbackScheme);

@override
String toString() {
  return 'EffectView.openWebAuth(token: $token, authUrl: $authUrl, callbackScheme: $callbackScheme)';
}


}

/// @nodoc
abstract mixin class $EffectView_OpenWebAuthCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_OpenWebAuthCopyWith(EffectView_OpenWebAuth value, $Res Function(EffectView_OpenWebAuth) _then) = _$EffectView_OpenWebAuthCopyWithImpl;
@useResult
$Res call({
 BigInt token, String authUrl, String callbackScheme
});




}
/// @nodoc
class _$EffectView_OpenWebAuthCopyWithImpl<$Res>
    implements $EffectView_OpenWebAuthCopyWith<$Res> {
  _$EffectView_OpenWebAuthCopyWithImpl(this._self, this._then);

  final EffectView_OpenWebAuth _self;
  final $Res Function(EffectView_OpenWebAuth) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? authUrl = null,Object? callbackScheme = null,}) {
  return _then(EffectView_OpenWebAuth(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,authUrl: null == authUrl ? _self.authUrl : authUrl // ignore: cast_nullable_to_non_nullable
as String,callbackScheme: null == callbackScheme ? _self.callbackScheme : callbackScheme // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_RunHttpTask extends EffectView {
  const EffectView_RunHttpTask({required this.token, required this.mutating}): super._();
  

 final  BigInt token;
 final  bool mutating;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_RunHttpTaskCopyWith<EffectView_RunHttpTask> get copyWith => _$EffectView_RunHttpTaskCopyWithImpl<EffectView_RunHttpTask>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_RunHttpTask&&(identical(other.token, token) || other.token == token)&&(identical(other.mutating, mutating) || other.mutating == mutating));
}


@override
int get hashCode => Object.hash(runtimeType,token,mutating);

@override
String toString() {
  return 'EffectView.runHttpTask(token: $token, mutating: $mutating)';
}


}

/// @nodoc
abstract mixin class $EffectView_RunHttpTaskCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_RunHttpTaskCopyWith(EffectView_RunHttpTask value, $Res Function(EffectView_RunHttpTask) _then) = _$EffectView_RunHttpTaskCopyWithImpl;
@useResult
$Res call({
 BigInt token, bool mutating
});




}
/// @nodoc
class _$EffectView_RunHttpTaskCopyWithImpl<$Res>
    implements $EffectView_RunHttpTaskCopyWith<$Res> {
  _$EffectView_RunHttpTaskCopyWithImpl(this._self, this._then);

  final EffectView_RunHttpTask _self;
  final $Res Function(EffectView_RunHttpTask) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? mutating = null,}) {
  return _then(EffectView_RunHttpTask(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,mutating: null == mutating ? _self.mutating : mutating // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class EffectView_RevealInFileManager extends EffectView {
  const EffectView_RevealInFileManager({required this.reference}): super._();
  

 final  String reference;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_RevealInFileManagerCopyWith<EffectView_RevealInFileManager> get copyWith => _$EffectView_RevealInFileManagerCopyWithImpl<EffectView_RevealInFileManager>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_RevealInFileManager&&(identical(other.reference, reference) || other.reference == reference));
}


@override
int get hashCode => Object.hash(runtimeType,reference);

@override
String toString() {
  return 'EffectView.revealInFileManager(reference: $reference)';
}


}

/// @nodoc
abstract mixin class $EffectView_RevealInFileManagerCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_RevealInFileManagerCopyWith(EffectView_RevealInFileManager value, $Res Function(EffectView_RevealInFileManager) _then) = _$EffectView_RevealInFileManagerCopyWithImpl;
@useResult
$Res call({
 String reference
});




}
/// @nodoc
class _$EffectView_RevealInFileManagerCopyWithImpl<$Res>
    implements $EffectView_RevealInFileManagerCopyWith<$Res> {
  _$EffectView_RevealInFileManagerCopyWithImpl(this._self, this._then);

  final EffectView_RevealInFileManager _self;
  final $Res Function(EffectView_RevealInFileManager) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reference = null,}) {
  return _then(EffectView_RevealInFileManager(
reference: null == reference ? _self.reference : reference // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EffectView_SetStatusItem extends EffectView {
  const EffectView_SetStatusItem({this.item}): super._();
  

 final  StatusItemView? item;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_SetStatusItemCopyWith<EffectView_SetStatusItem> get copyWith => _$EffectView_SetStatusItemCopyWithImpl<EffectView_SetStatusItem>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_SetStatusItem&&(identical(other.item, item) || other.item == item));
}


@override
int get hashCode => Object.hash(runtimeType,item);

@override
String toString() {
  return 'EffectView.setStatusItem(item: $item)';
}


}

/// @nodoc
abstract mixin class $EffectView_SetStatusItemCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_SetStatusItemCopyWith(EffectView_SetStatusItem value, $Res Function(EffectView_SetStatusItem) _then) = _$EffectView_SetStatusItemCopyWithImpl;
@useResult
$Res call({
 StatusItemView? item
});




}
/// @nodoc
class _$EffectView_SetStatusItemCopyWithImpl<$Res>
    implements $EffectView_SetStatusItemCopyWith<$Res> {
  _$EffectView_SetStatusItemCopyWithImpl(this._self, this._then);

  final EffectView_SetStatusItem _self;
  final $Res Function(EffectView_SetStatusItem) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? item = freezed,}) {
  return _then(EffectView_SetStatusItem(
item: freezed == item ? _self.item : item // ignore: cast_nullable_to_non_nullable
as StatusItemView?,
  ));
}


}

/// @nodoc


class EffectView_ActivateWindow extends EffectView {
  const EffectView_ActivateWindow(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_ActivateWindow);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EffectView.activateWindow()';
}


}




/// @nodoc


class EffectView_HideWindow extends EffectView {
  const EffectView_HideWindow(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_HideWindow);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EffectView.hideWindow()';
}


}




/// @nodoc


class EffectView_RequestApplicationTermination extends EffectView {
  const EffectView_RequestApplicationTermination(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_RequestApplicationTermination);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EffectView.requestApplicationTermination()';
}


}




/// @nodoc


class EffectView_WakeAt extends EffectView {
  const EffectView_WakeAt({required this.atMs}): super._();
  

 final  BigInt atMs;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EffectView_WakeAtCopyWith<EffectView_WakeAt> get copyWith => _$EffectView_WakeAtCopyWithImpl<EffectView_WakeAt>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EffectView_WakeAt&&(identical(other.atMs, atMs) || other.atMs == atMs));
}


@override
int get hashCode => Object.hash(runtimeType,atMs);

@override
String toString() {
  return 'EffectView.wakeAt(atMs: $atMs)';
}


}

/// @nodoc
abstract mixin class $EffectView_WakeAtCopyWith<$Res> implements $EffectViewCopyWith<$Res> {
  factory $EffectView_WakeAtCopyWith(EffectView_WakeAt value, $Res Function(EffectView_WakeAt) _then) = _$EffectView_WakeAtCopyWithImpl;
@useResult
$Res call({
 BigInt atMs
});




}
/// @nodoc
class _$EffectView_WakeAtCopyWithImpl<$Res>
    implements $EffectView_WakeAtCopyWith<$Res> {
  _$EffectView_WakeAtCopyWithImpl(this._self, this._then);

  final EffectView_WakeAt _self;
  final $Res Function(EffectView_WakeAt) _then;

/// Create a copy of EffectView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? atMs = null,}) {
  return _then(EffectView_WakeAt(
atMs: null == atMs ? _self.atMs : atMs // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc
mixin _$EventView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView()';
}


}

/// @nodoc
class $EventViewCopyWith<$Res>  {
$EventViewCopyWith(EventView _, $Res Function(EventView) __);
}


/// Adds pattern-matching-related methods to [EventView].
extension EventViewPatterns on EventView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( EventView_ConnectionsChanged value)?  connectionsChanged,TResult Function( EventView_ConnectionAdded value)?  connectionAdded,TResult Function( EventView_ConnectionUpdated value)?  connectionUpdated,TResult Function( EventView_ConnectionFailed value)?  connectionFailed,TResult Function( EventView_RemoteBrowseChanged value)?  remoteBrowseChanged,TResult Function( EventView_RemoteBrowseFailed value)?  remoteBrowseFailed,TResult Function( EventView_RemoteReauthorized value)?  remoteReauthorized,TResult Function( EventView_RemoteVaultOpened value)?  remoteVaultOpened,TResult Function( EventView_DropboxAuthCancelled value)?  dropboxAuthCancelled,TResult Function( EventView_Unlocked value)?  unlocked,TResult Function( EventView_Locked value)?  locked,TResult Function( EventView_ClipboardCleared value)?  clipboardCleared,TResult Function( EventView_ClipboardCopied value)?  clipboardCopied,TResult Function( EventView_ClipboardCopyFailed value)?  clipboardCopyFailed,TResult Function( EventView_WebsiteOpenFailed value)?  websiteOpenFailed,TResult Function( EventView_AttachmentExported value)?  attachmentExported,TResult Function( EventView_AttachmentExportFailed value)?  attachmentExportFailed,TResult Function( EventView_ImportChanged value)?  importChanged,TResult Function( EventView_ImportFailed value)?  importFailed,TResult Function( EventView_VaultExported value)?  vaultExported,TResult Function( EventView_VaultExportFailed value)?  vaultExportFailed,TResult Function( EventView_AttachmentPicker value)?  attachmentPicker,TResult Function( EventView_TotpSetup value)?  totpSetup,TResult Function( EventView_Save value)?  save,TResult Function( EventView_CloseSaveSettled value)?  closeSaveSettled,TResult Function( EventView_RecentSaveFailed value)?  recentSaveFailed,TResult Function( EventView_Created value)?  created,TResult Function( EventView_CreateFailed value)?  createFailed,TResult Function( EventView_QuickUnlockEnabled value)?  quickUnlockEnabled,TResult Function( EventView_QuickUnlockEnableFailed value)?  quickUnlockEnableFailed,TResult Function( EventView_QuickUnlockDisabled value)?  quickUnlockDisabled,TResult Function( EventView_QuickUnlockFailed value)?  quickUnlockFailed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case EventView_ConnectionsChanged() when connectionsChanged != null:
return connectionsChanged(_that);case EventView_ConnectionAdded() when connectionAdded != null:
return connectionAdded(_that);case EventView_ConnectionUpdated() when connectionUpdated != null:
return connectionUpdated(_that);case EventView_ConnectionFailed() when connectionFailed != null:
return connectionFailed(_that);case EventView_RemoteBrowseChanged() when remoteBrowseChanged != null:
return remoteBrowseChanged(_that);case EventView_RemoteBrowseFailed() when remoteBrowseFailed != null:
return remoteBrowseFailed(_that);case EventView_RemoteReauthorized() when remoteReauthorized != null:
return remoteReauthorized(_that);case EventView_RemoteVaultOpened() when remoteVaultOpened != null:
return remoteVaultOpened(_that);case EventView_DropboxAuthCancelled() when dropboxAuthCancelled != null:
return dropboxAuthCancelled(_that);case EventView_Unlocked() when unlocked != null:
return unlocked(_that);case EventView_Locked() when locked != null:
return locked(_that);case EventView_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared(_that);case EventView_ClipboardCopied() when clipboardCopied != null:
return clipboardCopied(_that);case EventView_ClipboardCopyFailed() when clipboardCopyFailed != null:
return clipboardCopyFailed(_that);case EventView_WebsiteOpenFailed() when websiteOpenFailed != null:
return websiteOpenFailed(_that);case EventView_AttachmentExported() when attachmentExported != null:
return attachmentExported(_that);case EventView_AttachmentExportFailed() when attachmentExportFailed != null:
return attachmentExportFailed(_that);case EventView_ImportChanged() when importChanged != null:
return importChanged(_that);case EventView_ImportFailed() when importFailed != null:
return importFailed(_that);case EventView_VaultExported() when vaultExported != null:
return vaultExported(_that);case EventView_VaultExportFailed() when vaultExportFailed != null:
return vaultExportFailed(_that);case EventView_AttachmentPicker() when attachmentPicker != null:
return attachmentPicker(_that);case EventView_TotpSetup() when totpSetup != null:
return totpSetup(_that);case EventView_Save() when save != null:
return save(_that);case EventView_CloseSaveSettled() when closeSaveSettled != null:
return closeSaveSettled(_that);case EventView_RecentSaveFailed() when recentSaveFailed != null:
return recentSaveFailed(_that);case EventView_Created() when created != null:
return created(_that);case EventView_CreateFailed() when createFailed != null:
return createFailed(_that);case EventView_QuickUnlockEnabled() when quickUnlockEnabled != null:
return quickUnlockEnabled(_that);case EventView_QuickUnlockEnableFailed() when quickUnlockEnableFailed != null:
return quickUnlockEnableFailed(_that);case EventView_QuickUnlockDisabled() when quickUnlockDisabled != null:
return quickUnlockDisabled(_that);case EventView_QuickUnlockFailed() when quickUnlockFailed != null:
return quickUnlockFailed(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( EventView_ConnectionsChanged value)  connectionsChanged,required TResult Function( EventView_ConnectionAdded value)  connectionAdded,required TResult Function( EventView_ConnectionUpdated value)  connectionUpdated,required TResult Function( EventView_ConnectionFailed value)  connectionFailed,required TResult Function( EventView_RemoteBrowseChanged value)  remoteBrowseChanged,required TResult Function( EventView_RemoteBrowseFailed value)  remoteBrowseFailed,required TResult Function( EventView_RemoteReauthorized value)  remoteReauthorized,required TResult Function( EventView_RemoteVaultOpened value)  remoteVaultOpened,required TResult Function( EventView_DropboxAuthCancelled value)  dropboxAuthCancelled,required TResult Function( EventView_Unlocked value)  unlocked,required TResult Function( EventView_Locked value)  locked,required TResult Function( EventView_ClipboardCleared value)  clipboardCleared,required TResult Function( EventView_ClipboardCopied value)  clipboardCopied,required TResult Function( EventView_ClipboardCopyFailed value)  clipboardCopyFailed,required TResult Function( EventView_WebsiteOpenFailed value)  websiteOpenFailed,required TResult Function( EventView_AttachmentExported value)  attachmentExported,required TResult Function( EventView_AttachmentExportFailed value)  attachmentExportFailed,required TResult Function( EventView_ImportChanged value)  importChanged,required TResult Function( EventView_ImportFailed value)  importFailed,required TResult Function( EventView_VaultExported value)  vaultExported,required TResult Function( EventView_VaultExportFailed value)  vaultExportFailed,required TResult Function( EventView_AttachmentPicker value)  attachmentPicker,required TResult Function( EventView_TotpSetup value)  totpSetup,required TResult Function( EventView_Save value)  save,required TResult Function( EventView_CloseSaveSettled value)  closeSaveSettled,required TResult Function( EventView_RecentSaveFailed value)  recentSaveFailed,required TResult Function( EventView_Created value)  created,required TResult Function( EventView_CreateFailed value)  createFailed,required TResult Function( EventView_QuickUnlockEnabled value)  quickUnlockEnabled,required TResult Function( EventView_QuickUnlockEnableFailed value)  quickUnlockEnableFailed,required TResult Function( EventView_QuickUnlockDisabled value)  quickUnlockDisabled,required TResult Function( EventView_QuickUnlockFailed value)  quickUnlockFailed,}){
final _that = this;
switch (_that) {
case EventView_ConnectionsChanged():
return connectionsChanged(_that);case EventView_ConnectionAdded():
return connectionAdded(_that);case EventView_ConnectionUpdated():
return connectionUpdated(_that);case EventView_ConnectionFailed():
return connectionFailed(_that);case EventView_RemoteBrowseChanged():
return remoteBrowseChanged(_that);case EventView_RemoteBrowseFailed():
return remoteBrowseFailed(_that);case EventView_RemoteReauthorized():
return remoteReauthorized(_that);case EventView_RemoteVaultOpened():
return remoteVaultOpened(_that);case EventView_DropboxAuthCancelled():
return dropboxAuthCancelled(_that);case EventView_Unlocked():
return unlocked(_that);case EventView_Locked():
return locked(_that);case EventView_ClipboardCleared():
return clipboardCleared(_that);case EventView_ClipboardCopied():
return clipboardCopied(_that);case EventView_ClipboardCopyFailed():
return clipboardCopyFailed(_that);case EventView_WebsiteOpenFailed():
return websiteOpenFailed(_that);case EventView_AttachmentExported():
return attachmentExported(_that);case EventView_AttachmentExportFailed():
return attachmentExportFailed(_that);case EventView_ImportChanged():
return importChanged(_that);case EventView_ImportFailed():
return importFailed(_that);case EventView_VaultExported():
return vaultExported(_that);case EventView_VaultExportFailed():
return vaultExportFailed(_that);case EventView_AttachmentPicker():
return attachmentPicker(_that);case EventView_TotpSetup():
return totpSetup(_that);case EventView_Save():
return save(_that);case EventView_CloseSaveSettled():
return closeSaveSettled(_that);case EventView_RecentSaveFailed():
return recentSaveFailed(_that);case EventView_Created():
return created(_that);case EventView_CreateFailed():
return createFailed(_that);case EventView_QuickUnlockEnabled():
return quickUnlockEnabled(_that);case EventView_QuickUnlockEnableFailed():
return quickUnlockEnableFailed(_that);case EventView_QuickUnlockDisabled():
return quickUnlockDisabled(_that);case EventView_QuickUnlockFailed():
return quickUnlockFailed(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( EventView_ConnectionsChanged value)?  connectionsChanged,TResult? Function( EventView_ConnectionAdded value)?  connectionAdded,TResult? Function( EventView_ConnectionUpdated value)?  connectionUpdated,TResult? Function( EventView_ConnectionFailed value)?  connectionFailed,TResult? Function( EventView_RemoteBrowseChanged value)?  remoteBrowseChanged,TResult? Function( EventView_RemoteBrowseFailed value)?  remoteBrowseFailed,TResult? Function( EventView_RemoteReauthorized value)?  remoteReauthorized,TResult? Function( EventView_RemoteVaultOpened value)?  remoteVaultOpened,TResult? Function( EventView_DropboxAuthCancelled value)?  dropboxAuthCancelled,TResult? Function( EventView_Unlocked value)?  unlocked,TResult? Function( EventView_Locked value)?  locked,TResult? Function( EventView_ClipboardCleared value)?  clipboardCleared,TResult? Function( EventView_ClipboardCopied value)?  clipboardCopied,TResult? Function( EventView_ClipboardCopyFailed value)?  clipboardCopyFailed,TResult? Function( EventView_WebsiteOpenFailed value)?  websiteOpenFailed,TResult? Function( EventView_AttachmentExported value)?  attachmentExported,TResult? Function( EventView_AttachmentExportFailed value)?  attachmentExportFailed,TResult? Function( EventView_ImportChanged value)?  importChanged,TResult? Function( EventView_ImportFailed value)?  importFailed,TResult? Function( EventView_VaultExported value)?  vaultExported,TResult? Function( EventView_VaultExportFailed value)?  vaultExportFailed,TResult? Function( EventView_AttachmentPicker value)?  attachmentPicker,TResult? Function( EventView_TotpSetup value)?  totpSetup,TResult? Function( EventView_Save value)?  save,TResult? Function( EventView_CloseSaveSettled value)?  closeSaveSettled,TResult? Function( EventView_RecentSaveFailed value)?  recentSaveFailed,TResult? Function( EventView_Created value)?  created,TResult? Function( EventView_CreateFailed value)?  createFailed,TResult? Function( EventView_QuickUnlockEnabled value)?  quickUnlockEnabled,TResult? Function( EventView_QuickUnlockEnableFailed value)?  quickUnlockEnableFailed,TResult? Function( EventView_QuickUnlockDisabled value)?  quickUnlockDisabled,TResult? Function( EventView_QuickUnlockFailed value)?  quickUnlockFailed,}){
final _that = this;
switch (_that) {
case EventView_ConnectionsChanged() when connectionsChanged != null:
return connectionsChanged(_that);case EventView_ConnectionAdded() when connectionAdded != null:
return connectionAdded(_that);case EventView_ConnectionUpdated() when connectionUpdated != null:
return connectionUpdated(_that);case EventView_ConnectionFailed() when connectionFailed != null:
return connectionFailed(_that);case EventView_RemoteBrowseChanged() when remoteBrowseChanged != null:
return remoteBrowseChanged(_that);case EventView_RemoteBrowseFailed() when remoteBrowseFailed != null:
return remoteBrowseFailed(_that);case EventView_RemoteReauthorized() when remoteReauthorized != null:
return remoteReauthorized(_that);case EventView_RemoteVaultOpened() when remoteVaultOpened != null:
return remoteVaultOpened(_that);case EventView_DropboxAuthCancelled() when dropboxAuthCancelled != null:
return dropboxAuthCancelled(_that);case EventView_Unlocked() when unlocked != null:
return unlocked(_that);case EventView_Locked() when locked != null:
return locked(_that);case EventView_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared(_that);case EventView_ClipboardCopied() when clipboardCopied != null:
return clipboardCopied(_that);case EventView_ClipboardCopyFailed() when clipboardCopyFailed != null:
return clipboardCopyFailed(_that);case EventView_WebsiteOpenFailed() when websiteOpenFailed != null:
return websiteOpenFailed(_that);case EventView_AttachmentExported() when attachmentExported != null:
return attachmentExported(_that);case EventView_AttachmentExportFailed() when attachmentExportFailed != null:
return attachmentExportFailed(_that);case EventView_ImportChanged() when importChanged != null:
return importChanged(_that);case EventView_ImportFailed() when importFailed != null:
return importFailed(_that);case EventView_VaultExported() when vaultExported != null:
return vaultExported(_that);case EventView_VaultExportFailed() when vaultExportFailed != null:
return vaultExportFailed(_that);case EventView_AttachmentPicker() when attachmentPicker != null:
return attachmentPicker(_that);case EventView_TotpSetup() when totpSetup != null:
return totpSetup(_that);case EventView_Save() when save != null:
return save(_that);case EventView_CloseSaveSettled() when closeSaveSettled != null:
return closeSaveSettled(_that);case EventView_RecentSaveFailed() when recentSaveFailed != null:
return recentSaveFailed(_that);case EventView_Created() when created != null:
return created(_that);case EventView_CreateFailed() when createFailed != null:
return createFailed(_that);case EventView_QuickUnlockEnabled() when quickUnlockEnabled != null:
return quickUnlockEnabled(_that);case EventView_QuickUnlockEnableFailed() when quickUnlockEnableFailed != null:
return quickUnlockEnableFailed(_that);case EventView_QuickUnlockDisabled() when quickUnlockDisabled != null:
return quickUnlockDisabled(_that);case EventView_QuickUnlockFailed() when quickUnlockFailed != null:
return quickUnlockFailed(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  connectionsChanged,TResult Function( String id)?  connectionAdded,TResult Function( String id)?  connectionUpdated,TResult Function( RemoteErrorView error)?  connectionFailed,TResult Function()?  remoteBrowseChanged,TResult Function( RemoteErrorView error)?  remoteBrowseFailed,TResult Function( String id)?  remoteReauthorized,TResult Function( String id)?  remoteVaultOpened,TResult Function()?  dropboxAuthCancelled,TResult Function()?  unlocked,TResult Function( LockReasonView reason)?  locked,TResult Function()?  clipboardCleared,TResult Function( ClipboardSourceView source,  ClipboardFieldView field,  BigInt clearAfterMs)?  clipboardCopied,TResult Function()?  clipboardCopyFailed,TResult Function()?  websiteOpenFailed,TResult Function()?  attachmentExported,TResult Function( FileErrorView error)?  attachmentExportFailed,TResult Function()?  importChanged,TResult Function( TransferFailureView error)?  importFailed,TResult Function( ExportFormatView format)?  vaultExported,TResult Function( TransferFailureView error)?  vaultExportFailed,TResult Function( DraftAttachmentStatusView status)?  attachmentPicker,TResult Function( TotpSetupStatusView status)?  totpSetup,TResult Function( SaveEventView event)?  save,TResult Function( String requestId)?  closeSaveSettled,TResult Function()?  recentSaveFailed,TResult Function()?  created,TResult Function( OpenErrorView error,  CreatedKeyFileStateView? keyFile)?  createFailed,TResult Function()?  quickUnlockEnabled,TResult Function( QuickUnlockErrorView error)?  quickUnlockEnableFailed,TResult Function()?  quickUnlockDisabled,TResult Function( QuickUnlockErrorView error)?  quickUnlockFailed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case EventView_ConnectionsChanged() when connectionsChanged != null:
return connectionsChanged();case EventView_ConnectionAdded() when connectionAdded != null:
return connectionAdded(_that.id);case EventView_ConnectionUpdated() when connectionUpdated != null:
return connectionUpdated(_that.id);case EventView_ConnectionFailed() when connectionFailed != null:
return connectionFailed(_that.error);case EventView_RemoteBrowseChanged() when remoteBrowseChanged != null:
return remoteBrowseChanged();case EventView_RemoteBrowseFailed() when remoteBrowseFailed != null:
return remoteBrowseFailed(_that.error);case EventView_RemoteReauthorized() when remoteReauthorized != null:
return remoteReauthorized(_that.id);case EventView_RemoteVaultOpened() when remoteVaultOpened != null:
return remoteVaultOpened(_that.id);case EventView_DropboxAuthCancelled() when dropboxAuthCancelled != null:
return dropboxAuthCancelled();case EventView_Unlocked() when unlocked != null:
return unlocked();case EventView_Locked() when locked != null:
return locked(_that.reason);case EventView_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared();case EventView_ClipboardCopied() when clipboardCopied != null:
return clipboardCopied(_that.source,_that.field,_that.clearAfterMs);case EventView_ClipboardCopyFailed() when clipboardCopyFailed != null:
return clipboardCopyFailed();case EventView_WebsiteOpenFailed() when websiteOpenFailed != null:
return websiteOpenFailed();case EventView_AttachmentExported() when attachmentExported != null:
return attachmentExported();case EventView_AttachmentExportFailed() when attachmentExportFailed != null:
return attachmentExportFailed(_that.error);case EventView_ImportChanged() when importChanged != null:
return importChanged();case EventView_ImportFailed() when importFailed != null:
return importFailed(_that.error);case EventView_VaultExported() when vaultExported != null:
return vaultExported(_that.format);case EventView_VaultExportFailed() when vaultExportFailed != null:
return vaultExportFailed(_that.error);case EventView_AttachmentPicker() when attachmentPicker != null:
return attachmentPicker(_that.status);case EventView_TotpSetup() when totpSetup != null:
return totpSetup(_that.status);case EventView_Save() when save != null:
return save(_that.event);case EventView_CloseSaveSettled() when closeSaveSettled != null:
return closeSaveSettled(_that.requestId);case EventView_RecentSaveFailed() when recentSaveFailed != null:
return recentSaveFailed();case EventView_Created() when created != null:
return created();case EventView_CreateFailed() when createFailed != null:
return createFailed(_that.error,_that.keyFile);case EventView_QuickUnlockEnabled() when quickUnlockEnabled != null:
return quickUnlockEnabled();case EventView_QuickUnlockEnableFailed() when quickUnlockEnableFailed != null:
return quickUnlockEnableFailed(_that.error);case EventView_QuickUnlockDisabled() when quickUnlockDisabled != null:
return quickUnlockDisabled();case EventView_QuickUnlockFailed() when quickUnlockFailed != null:
return quickUnlockFailed(_that.error);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  connectionsChanged,required TResult Function( String id)  connectionAdded,required TResult Function( String id)  connectionUpdated,required TResult Function( RemoteErrorView error)  connectionFailed,required TResult Function()  remoteBrowseChanged,required TResult Function( RemoteErrorView error)  remoteBrowseFailed,required TResult Function( String id)  remoteReauthorized,required TResult Function( String id)  remoteVaultOpened,required TResult Function()  dropboxAuthCancelled,required TResult Function()  unlocked,required TResult Function( LockReasonView reason)  locked,required TResult Function()  clipboardCleared,required TResult Function( ClipboardSourceView source,  ClipboardFieldView field,  BigInt clearAfterMs)  clipboardCopied,required TResult Function()  clipboardCopyFailed,required TResult Function()  websiteOpenFailed,required TResult Function()  attachmentExported,required TResult Function( FileErrorView error)  attachmentExportFailed,required TResult Function()  importChanged,required TResult Function( TransferFailureView error)  importFailed,required TResult Function( ExportFormatView format)  vaultExported,required TResult Function( TransferFailureView error)  vaultExportFailed,required TResult Function( DraftAttachmentStatusView status)  attachmentPicker,required TResult Function( TotpSetupStatusView status)  totpSetup,required TResult Function( SaveEventView event)  save,required TResult Function( String requestId)  closeSaveSettled,required TResult Function()  recentSaveFailed,required TResult Function()  created,required TResult Function( OpenErrorView error,  CreatedKeyFileStateView? keyFile)  createFailed,required TResult Function()  quickUnlockEnabled,required TResult Function( QuickUnlockErrorView error)  quickUnlockEnableFailed,required TResult Function()  quickUnlockDisabled,required TResult Function( QuickUnlockErrorView error)  quickUnlockFailed,}) {final _that = this;
switch (_that) {
case EventView_ConnectionsChanged():
return connectionsChanged();case EventView_ConnectionAdded():
return connectionAdded(_that.id);case EventView_ConnectionUpdated():
return connectionUpdated(_that.id);case EventView_ConnectionFailed():
return connectionFailed(_that.error);case EventView_RemoteBrowseChanged():
return remoteBrowseChanged();case EventView_RemoteBrowseFailed():
return remoteBrowseFailed(_that.error);case EventView_RemoteReauthorized():
return remoteReauthorized(_that.id);case EventView_RemoteVaultOpened():
return remoteVaultOpened(_that.id);case EventView_DropboxAuthCancelled():
return dropboxAuthCancelled();case EventView_Unlocked():
return unlocked();case EventView_Locked():
return locked(_that.reason);case EventView_ClipboardCleared():
return clipboardCleared();case EventView_ClipboardCopied():
return clipboardCopied(_that.source,_that.field,_that.clearAfterMs);case EventView_ClipboardCopyFailed():
return clipboardCopyFailed();case EventView_WebsiteOpenFailed():
return websiteOpenFailed();case EventView_AttachmentExported():
return attachmentExported();case EventView_AttachmentExportFailed():
return attachmentExportFailed(_that.error);case EventView_ImportChanged():
return importChanged();case EventView_ImportFailed():
return importFailed(_that.error);case EventView_VaultExported():
return vaultExported(_that.format);case EventView_VaultExportFailed():
return vaultExportFailed(_that.error);case EventView_AttachmentPicker():
return attachmentPicker(_that.status);case EventView_TotpSetup():
return totpSetup(_that.status);case EventView_Save():
return save(_that.event);case EventView_CloseSaveSettled():
return closeSaveSettled(_that.requestId);case EventView_RecentSaveFailed():
return recentSaveFailed();case EventView_Created():
return created();case EventView_CreateFailed():
return createFailed(_that.error,_that.keyFile);case EventView_QuickUnlockEnabled():
return quickUnlockEnabled();case EventView_QuickUnlockEnableFailed():
return quickUnlockEnableFailed(_that.error);case EventView_QuickUnlockDisabled():
return quickUnlockDisabled();case EventView_QuickUnlockFailed():
return quickUnlockFailed(_that.error);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  connectionsChanged,TResult? Function( String id)?  connectionAdded,TResult? Function( String id)?  connectionUpdated,TResult? Function( RemoteErrorView error)?  connectionFailed,TResult? Function()?  remoteBrowseChanged,TResult? Function( RemoteErrorView error)?  remoteBrowseFailed,TResult? Function( String id)?  remoteReauthorized,TResult? Function( String id)?  remoteVaultOpened,TResult? Function()?  dropboxAuthCancelled,TResult? Function()?  unlocked,TResult? Function( LockReasonView reason)?  locked,TResult? Function()?  clipboardCleared,TResult? Function( ClipboardSourceView source,  ClipboardFieldView field,  BigInt clearAfterMs)?  clipboardCopied,TResult? Function()?  clipboardCopyFailed,TResult? Function()?  websiteOpenFailed,TResult? Function()?  attachmentExported,TResult? Function( FileErrorView error)?  attachmentExportFailed,TResult? Function()?  importChanged,TResult? Function( TransferFailureView error)?  importFailed,TResult? Function( ExportFormatView format)?  vaultExported,TResult? Function( TransferFailureView error)?  vaultExportFailed,TResult? Function( DraftAttachmentStatusView status)?  attachmentPicker,TResult? Function( TotpSetupStatusView status)?  totpSetup,TResult? Function( SaveEventView event)?  save,TResult? Function( String requestId)?  closeSaveSettled,TResult? Function()?  recentSaveFailed,TResult? Function()?  created,TResult? Function( OpenErrorView error,  CreatedKeyFileStateView? keyFile)?  createFailed,TResult? Function()?  quickUnlockEnabled,TResult? Function( QuickUnlockErrorView error)?  quickUnlockEnableFailed,TResult? Function()?  quickUnlockDisabled,TResult? Function( QuickUnlockErrorView error)?  quickUnlockFailed,}) {final _that = this;
switch (_that) {
case EventView_ConnectionsChanged() when connectionsChanged != null:
return connectionsChanged();case EventView_ConnectionAdded() when connectionAdded != null:
return connectionAdded(_that.id);case EventView_ConnectionUpdated() when connectionUpdated != null:
return connectionUpdated(_that.id);case EventView_ConnectionFailed() when connectionFailed != null:
return connectionFailed(_that.error);case EventView_RemoteBrowseChanged() when remoteBrowseChanged != null:
return remoteBrowseChanged();case EventView_RemoteBrowseFailed() when remoteBrowseFailed != null:
return remoteBrowseFailed(_that.error);case EventView_RemoteReauthorized() when remoteReauthorized != null:
return remoteReauthorized(_that.id);case EventView_RemoteVaultOpened() when remoteVaultOpened != null:
return remoteVaultOpened(_that.id);case EventView_DropboxAuthCancelled() when dropboxAuthCancelled != null:
return dropboxAuthCancelled();case EventView_Unlocked() when unlocked != null:
return unlocked();case EventView_Locked() when locked != null:
return locked(_that.reason);case EventView_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared();case EventView_ClipboardCopied() when clipboardCopied != null:
return clipboardCopied(_that.source,_that.field,_that.clearAfterMs);case EventView_ClipboardCopyFailed() when clipboardCopyFailed != null:
return clipboardCopyFailed();case EventView_WebsiteOpenFailed() when websiteOpenFailed != null:
return websiteOpenFailed();case EventView_AttachmentExported() when attachmentExported != null:
return attachmentExported();case EventView_AttachmentExportFailed() when attachmentExportFailed != null:
return attachmentExportFailed(_that.error);case EventView_ImportChanged() when importChanged != null:
return importChanged();case EventView_ImportFailed() when importFailed != null:
return importFailed(_that.error);case EventView_VaultExported() when vaultExported != null:
return vaultExported(_that.format);case EventView_VaultExportFailed() when vaultExportFailed != null:
return vaultExportFailed(_that.error);case EventView_AttachmentPicker() when attachmentPicker != null:
return attachmentPicker(_that.status);case EventView_TotpSetup() when totpSetup != null:
return totpSetup(_that.status);case EventView_Save() when save != null:
return save(_that.event);case EventView_CloseSaveSettled() when closeSaveSettled != null:
return closeSaveSettled(_that.requestId);case EventView_RecentSaveFailed() when recentSaveFailed != null:
return recentSaveFailed();case EventView_Created() when created != null:
return created();case EventView_CreateFailed() when createFailed != null:
return createFailed(_that.error,_that.keyFile);case EventView_QuickUnlockEnabled() when quickUnlockEnabled != null:
return quickUnlockEnabled();case EventView_QuickUnlockEnableFailed() when quickUnlockEnableFailed != null:
return quickUnlockEnableFailed(_that.error);case EventView_QuickUnlockDisabled() when quickUnlockDisabled != null:
return quickUnlockDisabled();case EventView_QuickUnlockFailed() when quickUnlockFailed != null:
return quickUnlockFailed(_that.error);case _:
  return null;

}
}

}

/// @nodoc


class EventView_ConnectionsChanged extends EventView {
  const EventView_ConnectionsChanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ConnectionsChanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.connectionsChanged()';
}


}




/// @nodoc


class EventView_ConnectionAdded extends EventView {
  const EventView_ConnectionAdded({required this.id}): super._();
  

 final  String id;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_ConnectionAddedCopyWith<EventView_ConnectionAdded> get copyWith => _$EventView_ConnectionAddedCopyWithImpl<EventView_ConnectionAdded>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ConnectionAdded&&(identical(other.id, id) || other.id == id));
}


@override
int get hashCode => Object.hash(runtimeType,id);

@override
String toString() {
  return 'EventView.connectionAdded(id: $id)';
}


}

/// @nodoc
abstract mixin class $EventView_ConnectionAddedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_ConnectionAddedCopyWith(EventView_ConnectionAdded value, $Res Function(EventView_ConnectionAdded) _then) = _$EventView_ConnectionAddedCopyWithImpl;
@useResult
$Res call({
 String id
});




}
/// @nodoc
class _$EventView_ConnectionAddedCopyWithImpl<$Res>
    implements $EventView_ConnectionAddedCopyWith<$Res> {
  _$EventView_ConnectionAddedCopyWithImpl(this._self, this._then);

  final EventView_ConnectionAdded _self;
  final $Res Function(EventView_ConnectionAdded) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,}) {
  return _then(EventView_ConnectionAdded(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EventView_ConnectionUpdated extends EventView {
  const EventView_ConnectionUpdated({required this.id}): super._();
  

 final  String id;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_ConnectionUpdatedCopyWith<EventView_ConnectionUpdated> get copyWith => _$EventView_ConnectionUpdatedCopyWithImpl<EventView_ConnectionUpdated>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ConnectionUpdated&&(identical(other.id, id) || other.id == id));
}


@override
int get hashCode => Object.hash(runtimeType,id);

@override
String toString() {
  return 'EventView.connectionUpdated(id: $id)';
}


}

/// @nodoc
abstract mixin class $EventView_ConnectionUpdatedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_ConnectionUpdatedCopyWith(EventView_ConnectionUpdated value, $Res Function(EventView_ConnectionUpdated) _then) = _$EventView_ConnectionUpdatedCopyWithImpl;
@useResult
$Res call({
 String id
});




}
/// @nodoc
class _$EventView_ConnectionUpdatedCopyWithImpl<$Res>
    implements $EventView_ConnectionUpdatedCopyWith<$Res> {
  _$EventView_ConnectionUpdatedCopyWithImpl(this._self, this._then);

  final EventView_ConnectionUpdated _self;
  final $Res Function(EventView_ConnectionUpdated) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,}) {
  return _then(EventView_ConnectionUpdated(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EventView_ConnectionFailed extends EventView {
  const EventView_ConnectionFailed({required this.error}): super._();
  

 final  RemoteErrorView error;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_ConnectionFailedCopyWith<EventView_ConnectionFailed> get copyWith => _$EventView_ConnectionFailedCopyWithImpl<EventView_ConnectionFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ConnectionFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'EventView.connectionFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $EventView_ConnectionFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_ConnectionFailedCopyWith(EventView_ConnectionFailed value, $Res Function(EventView_ConnectionFailed) _then) = _$EventView_ConnectionFailedCopyWithImpl;
@useResult
$Res call({
 RemoteErrorView error
});




}
/// @nodoc
class _$EventView_ConnectionFailedCopyWithImpl<$Res>
    implements $EventView_ConnectionFailedCopyWith<$Res> {
  _$EventView_ConnectionFailedCopyWithImpl(this._self, this._then);

  final EventView_ConnectionFailed _self;
  final $Res Function(EventView_ConnectionFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(EventView_ConnectionFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as RemoteErrorView,
  ));
}


}

/// @nodoc


class EventView_RemoteBrowseChanged extends EventView {
  const EventView_RemoteBrowseChanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_RemoteBrowseChanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.remoteBrowseChanged()';
}


}




/// @nodoc


class EventView_RemoteBrowseFailed extends EventView {
  const EventView_RemoteBrowseFailed({required this.error}): super._();
  

 final  RemoteErrorView error;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_RemoteBrowseFailedCopyWith<EventView_RemoteBrowseFailed> get copyWith => _$EventView_RemoteBrowseFailedCopyWithImpl<EventView_RemoteBrowseFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_RemoteBrowseFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'EventView.remoteBrowseFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $EventView_RemoteBrowseFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_RemoteBrowseFailedCopyWith(EventView_RemoteBrowseFailed value, $Res Function(EventView_RemoteBrowseFailed) _then) = _$EventView_RemoteBrowseFailedCopyWithImpl;
@useResult
$Res call({
 RemoteErrorView error
});




}
/// @nodoc
class _$EventView_RemoteBrowseFailedCopyWithImpl<$Res>
    implements $EventView_RemoteBrowseFailedCopyWith<$Res> {
  _$EventView_RemoteBrowseFailedCopyWithImpl(this._self, this._then);

  final EventView_RemoteBrowseFailed _self;
  final $Res Function(EventView_RemoteBrowseFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(EventView_RemoteBrowseFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as RemoteErrorView,
  ));
}


}

/// @nodoc


class EventView_RemoteReauthorized extends EventView {
  const EventView_RemoteReauthorized({required this.id}): super._();
  

 final  String id;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_RemoteReauthorizedCopyWith<EventView_RemoteReauthorized> get copyWith => _$EventView_RemoteReauthorizedCopyWithImpl<EventView_RemoteReauthorized>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_RemoteReauthorized&&(identical(other.id, id) || other.id == id));
}


@override
int get hashCode => Object.hash(runtimeType,id);

@override
String toString() {
  return 'EventView.remoteReauthorized(id: $id)';
}


}

/// @nodoc
abstract mixin class $EventView_RemoteReauthorizedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_RemoteReauthorizedCopyWith(EventView_RemoteReauthorized value, $Res Function(EventView_RemoteReauthorized) _then) = _$EventView_RemoteReauthorizedCopyWithImpl;
@useResult
$Res call({
 String id
});




}
/// @nodoc
class _$EventView_RemoteReauthorizedCopyWithImpl<$Res>
    implements $EventView_RemoteReauthorizedCopyWith<$Res> {
  _$EventView_RemoteReauthorizedCopyWithImpl(this._self, this._then);

  final EventView_RemoteReauthorized _self;
  final $Res Function(EventView_RemoteReauthorized) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,}) {
  return _then(EventView_RemoteReauthorized(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EventView_RemoteVaultOpened extends EventView {
  const EventView_RemoteVaultOpened({required this.id}): super._();
  

 final  String id;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_RemoteVaultOpenedCopyWith<EventView_RemoteVaultOpened> get copyWith => _$EventView_RemoteVaultOpenedCopyWithImpl<EventView_RemoteVaultOpened>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_RemoteVaultOpened&&(identical(other.id, id) || other.id == id));
}


@override
int get hashCode => Object.hash(runtimeType,id);

@override
String toString() {
  return 'EventView.remoteVaultOpened(id: $id)';
}


}

/// @nodoc
abstract mixin class $EventView_RemoteVaultOpenedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_RemoteVaultOpenedCopyWith(EventView_RemoteVaultOpened value, $Res Function(EventView_RemoteVaultOpened) _then) = _$EventView_RemoteVaultOpenedCopyWithImpl;
@useResult
$Res call({
 String id
});




}
/// @nodoc
class _$EventView_RemoteVaultOpenedCopyWithImpl<$Res>
    implements $EventView_RemoteVaultOpenedCopyWith<$Res> {
  _$EventView_RemoteVaultOpenedCopyWithImpl(this._self, this._then);

  final EventView_RemoteVaultOpened _self;
  final $Res Function(EventView_RemoteVaultOpened) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,}) {
  return _then(EventView_RemoteVaultOpened(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EventView_DropboxAuthCancelled extends EventView {
  const EventView_DropboxAuthCancelled(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_DropboxAuthCancelled);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.dropboxAuthCancelled()';
}


}




/// @nodoc


class EventView_Unlocked extends EventView {
  const EventView_Unlocked(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_Unlocked);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.unlocked()';
}


}




/// @nodoc


class EventView_Locked extends EventView {
  const EventView_Locked({required this.reason}): super._();
  

 final  LockReasonView reason;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_LockedCopyWith<EventView_Locked> get copyWith => _$EventView_LockedCopyWithImpl<EventView_Locked>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_Locked&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode => Object.hash(runtimeType,reason);

@override
String toString() {
  return 'EventView.locked(reason: $reason)';
}


}

/// @nodoc
abstract mixin class $EventView_LockedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_LockedCopyWith(EventView_Locked value, $Res Function(EventView_Locked) _then) = _$EventView_LockedCopyWithImpl;
@useResult
$Res call({
 LockReasonView reason
});




}
/// @nodoc
class _$EventView_LockedCopyWithImpl<$Res>
    implements $EventView_LockedCopyWith<$Res> {
  _$EventView_LockedCopyWithImpl(this._self, this._then);

  final EventView_Locked _self;
  final $Res Function(EventView_Locked) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reason = null,}) {
  return _then(EventView_Locked(
reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as LockReasonView,
  ));
}


}

/// @nodoc


class EventView_ClipboardCleared extends EventView {
  const EventView_ClipboardCleared(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ClipboardCleared);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.clipboardCleared()';
}


}




/// @nodoc


class EventView_ClipboardCopied extends EventView {
  const EventView_ClipboardCopied({required this.source, required this.field, required this.clearAfterMs}): super._();
  

 final  ClipboardSourceView source;
 final  ClipboardFieldView field;
 final  BigInt clearAfterMs;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_ClipboardCopiedCopyWith<EventView_ClipboardCopied> get copyWith => _$EventView_ClipboardCopiedCopyWithImpl<EventView_ClipboardCopied>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ClipboardCopied&&(identical(other.source, source) || other.source == source)&&(identical(other.field, field) || other.field == field)&&(identical(other.clearAfterMs, clearAfterMs) || other.clearAfterMs == clearAfterMs));
}


@override
int get hashCode => Object.hash(runtimeType,source,field,clearAfterMs);

@override
String toString() {
  return 'EventView.clipboardCopied(source: $source, field: $field, clearAfterMs: $clearAfterMs)';
}


}

/// @nodoc
abstract mixin class $EventView_ClipboardCopiedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_ClipboardCopiedCopyWith(EventView_ClipboardCopied value, $Res Function(EventView_ClipboardCopied) _then) = _$EventView_ClipboardCopiedCopyWithImpl;
@useResult
$Res call({
 ClipboardSourceView source, ClipboardFieldView field, BigInt clearAfterMs
});


$ClipboardFieldViewCopyWith<$Res> get field;

}
/// @nodoc
class _$EventView_ClipboardCopiedCopyWithImpl<$Res>
    implements $EventView_ClipboardCopiedCopyWith<$Res> {
  _$EventView_ClipboardCopiedCopyWithImpl(this._self, this._then);

  final EventView_ClipboardCopied _self;
  final $Res Function(EventView_ClipboardCopied) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? source = null,Object? field = null,Object? clearAfterMs = null,}) {
  return _then(EventView_ClipboardCopied(
source: null == source ? _self.source : source // ignore: cast_nullable_to_non_nullable
as ClipboardSourceView,field: null == field ? _self.field : field // ignore: cast_nullable_to_non_nullable
as ClipboardFieldView,clearAfterMs: null == clearAfterMs ? _self.clearAfterMs : clearAfterMs // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ClipboardFieldViewCopyWith<$Res> get field {
  
  return $ClipboardFieldViewCopyWith<$Res>(_self.field, (value) {
    return _then(_self.copyWith(field: value));
  });
}
}

/// @nodoc


class EventView_ClipboardCopyFailed extends EventView {
  const EventView_ClipboardCopyFailed(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ClipboardCopyFailed);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.clipboardCopyFailed()';
}


}




/// @nodoc


class EventView_WebsiteOpenFailed extends EventView {
  const EventView_WebsiteOpenFailed(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_WebsiteOpenFailed);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.websiteOpenFailed()';
}


}




/// @nodoc


class EventView_AttachmentExported extends EventView {
  const EventView_AttachmentExported(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_AttachmentExported);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.attachmentExported()';
}


}




/// @nodoc


class EventView_AttachmentExportFailed extends EventView {
  const EventView_AttachmentExportFailed({required this.error}): super._();
  

 final  FileErrorView error;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_AttachmentExportFailedCopyWith<EventView_AttachmentExportFailed> get copyWith => _$EventView_AttachmentExportFailedCopyWithImpl<EventView_AttachmentExportFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_AttachmentExportFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'EventView.attachmentExportFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $EventView_AttachmentExportFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_AttachmentExportFailedCopyWith(EventView_AttachmentExportFailed value, $Res Function(EventView_AttachmentExportFailed) _then) = _$EventView_AttachmentExportFailedCopyWithImpl;
@useResult
$Res call({
 FileErrorView error
});




}
/// @nodoc
class _$EventView_AttachmentExportFailedCopyWithImpl<$Res>
    implements $EventView_AttachmentExportFailedCopyWith<$Res> {
  _$EventView_AttachmentExportFailedCopyWithImpl(this._self, this._then);

  final EventView_AttachmentExportFailed _self;
  final $Res Function(EventView_AttachmentExportFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(EventView_AttachmentExportFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView,
  ));
}


}

/// @nodoc


class EventView_ImportChanged extends EventView {
  const EventView_ImportChanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ImportChanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.importChanged()';
}


}




/// @nodoc


class EventView_ImportFailed extends EventView {
  const EventView_ImportFailed({required this.error}): super._();
  

 final  TransferFailureView error;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_ImportFailedCopyWith<EventView_ImportFailed> get copyWith => _$EventView_ImportFailedCopyWithImpl<EventView_ImportFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_ImportFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'EventView.importFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $EventView_ImportFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_ImportFailedCopyWith(EventView_ImportFailed value, $Res Function(EventView_ImportFailed) _then) = _$EventView_ImportFailedCopyWithImpl;
@useResult
$Res call({
 TransferFailureView error
});


$TransferFailureViewCopyWith<$Res> get error;

}
/// @nodoc
class _$EventView_ImportFailedCopyWithImpl<$Res>
    implements $EventView_ImportFailedCopyWith<$Res> {
  _$EventView_ImportFailedCopyWithImpl(this._self, this._then);

  final EventView_ImportFailed _self;
  final $Res Function(EventView_ImportFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(EventView_ImportFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as TransferFailureView,
  ));
}

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TransferFailureViewCopyWith<$Res> get error {
  
  return $TransferFailureViewCopyWith<$Res>(_self.error, (value) {
    return _then(_self.copyWith(error: value));
  });
}
}

/// @nodoc


class EventView_VaultExported extends EventView {
  const EventView_VaultExported({required this.format}): super._();
  

 final  ExportFormatView format;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_VaultExportedCopyWith<EventView_VaultExported> get copyWith => _$EventView_VaultExportedCopyWithImpl<EventView_VaultExported>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_VaultExported&&(identical(other.format, format) || other.format == format));
}


@override
int get hashCode => Object.hash(runtimeType,format);

@override
String toString() {
  return 'EventView.vaultExported(format: $format)';
}


}

/// @nodoc
abstract mixin class $EventView_VaultExportedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_VaultExportedCopyWith(EventView_VaultExported value, $Res Function(EventView_VaultExported) _then) = _$EventView_VaultExportedCopyWithImpl;
@useResult
$Res call({
 ExportFormatView format
});




}
/// @nodoc
class _$EventView_VaultExportedCopyWithImpl<$Res>
    implements $EventView_VaultExportedCopyWith<$Res> {
  _$EventView_VaultExportedCopyWithImpl(this._self, this._then);

  final EventView_VaultExported _self;
  final $Res Function(EventView_VaultExported) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? format = null,}) {
  return _then(EventView_VaultExported(
format: null == format ? _self.format : format // ignore: cast_nullable_to_non_nullable
as ExportFormatView,
  ));
}


}

/// @nodoc


class EventView_VaultExportFailed extends EventView {
  const EventView_VaultExportFailed({required this.error}): super._();
  

 final  TransferFailureView error;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_VaultExportFailedCopyWith<EventView_VaultExportFailed> get copyWith => _$EventView_VaultExportFailedCopyWithImpl<EventView_VaultExportFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_VaultExportFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'EventView.vaultExportFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $EventView_VaultExportFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_VaultExportFailedCopyWith(EventView_VaultExportFailed value, $Res Function(EventView_VaultExportFailed) _then) = _$EventView_VaultExportFailedCopyWithImpl;
@useResult
$Res call({
 TransferFailureView error
});


$TransferFailureViewCopyWith<$Res> get error;

}
/// @nodoc
class _$EventView_VaultExportFailedCopyWithImpl<$Res>
    implements $EventView_VaultExportFailedCopyWith<$Res> {
  _$EventView_VaultExportFailedCopyWithImpl(this._self, this._then);

  final EventView_VaultExportFailed _self;
  final $Res Function(EventView_VaultExportFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(EventView_VaultExportFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as TransferFailureView,
  ));
}

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TransferFailureViewCopyWith<$Res> get error {
  
  return $TransferFailureViewCopyWith<$Res>(_self.error, (value) {
    return _then(_self.copyWith(error: value));
  });
}
}

/// @nodoc


class EventView_AttachmentPicker extends EventView {
  const EventView_AttachmentPicker({required this.status}): super._();
  

 final  DraftAttachmentStatusView status;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_AttachmentPickerCopyWith<EventView_AttachmentPicker> get copyWith => _$EventView_AttachmentPickerCopyWithImpl<EventView_AttachmentPicker>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_AttachmentPicker&&(identical(other.status, status) || other.status == status));
}


@override
int get hashCode => Object.hash(runtimeType,status);

@override
String toString() {
  return 'EventView.attachmentPicker(status: $status)';
}


}

/// @nodoc
abstract mixin class $EventView_AttachmentPickerCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_AttachmentPickerCopyWith(EventView_AttachmentPicker value, $Res Function(EventView_AttachmentPicker) _then) = _$EventView_AttachmentPickerCopyWithImpl;
@useResult
$Res call({
 DraftAttachmentStatusView status
});


$DraftAttachmentStatusViewCopyWith<$Res> get status;

}
/// @nodoc
class _$EventView_AttachmentPickerCopyWithImpl<$Res>
    implements $EventView_AttachmentPickerCopyWith<$Res> {
  _$EventView_AttachmentPickerCopyWithImpl(this._self, this._then);

  final EventView_AttachmentPicker _self;
  final $Res Function(EventView_AttachmentPicker) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? status = null,}) {
  return _then(EventView_AttachmentPicker(
status: null == status ? _self.status : status // ignore: cast_nullable_to_non_nullable
as DraftAttachmentStatusView,
  ));
}

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DraftAttachmentStatusViewCopyWith<$Res> get status {
  
  return $DraftAttachmentStatusViewCopyWith<$Res>(_self.status, (value) {
    return _then(_self.copyWith(status: value));
  });
}
}

/// @nodoc


class EventView_TotpSetup extends EventView {
  const EventView_TotpSetup({required this.status}): super._();
  

 final  TotpSetupStatusView status;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_TotpSetupCopyWith<EventView_TotpSetup> get copyWith => _$EventView_TotpSetupCopyWithImpl<EventView_TotpSetup>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_TotpSetup&&(identical(other.status, status) || other.status == status));
}


@override
int get hashCode => Object.hash(runtimeType,status);

@override
String toString() {
  return 'EventView.totpSetup(status: $status)';
}


}

/// @nodoc
abstract mixin class $EventView_TotpSetupCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_TotpSetupCopyWith(EventView_TotpSetup value, $Res Function(EventView_TotpSetup) _then) = _$EventView_TotpSetupCopyWithImpl;
@useResult
$Res call({
 TotpSetupStatusView status
});


$TotpSetupStatusViewCopyWith<$Res> get status;

}
/// @nodoc
class _$EventView_TotpSetupCopyWithImpl<$Res>
    implements $EventView_TotpSetupCopyWith<$Res> {
  _$EventView_TotpSetupCopyWithImpl(this._self, this._then);

  final EventView_TotpSetup _self;
  final $Res Function(EventView_TotpSetup) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? status = null,}) {
  return _then(EventView_TotpSetup(
status: null == status ? _self.status : status // ignore: cast_nullable_to_non_nullable
as TotpSetupStatusView,
  ));
}

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TotpSetupStatusViewCopyWith<$Res> get status {
  
  return $TotpSetupStatusViewCopyWith<$Res>(_self.status, (value) {
    return _then(_self.copyWith(status: value));
  });
}
}

/// @nodoc


class EventView_Save extends EventView {
  const EventView_Save({required this.event}): super._();
  

 final  SaveEventView event;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_SaveCopyWith<EventView_Save> get copyWith => _$EventView_SaveCopyWithImpl<EventView_Save>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_Save&&(identical(other.event, event) || other.event == event));
}


@override
int get hashCode => Object.hash(runtimeType,event);

@override
String toString() {
  return 'EventView.save(event: $event)';
}


}

/// @nodoc
abstract mixin class $EventView_SaveCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_SaveCopyWith(EventView_Save value, $Res Function(EventView_Save) _then) = _$EventView_SaveCopyWithImpl;
@useResult
$Res call({
 SaveEventView event
});


$SaveEventViewCopyWith<$Res> get event;

}
/// @nodoc
class _$EventView_SaveCopyWithImpl<$Res>
    implements $EventView_SaveCopyWith<$Res> {
  _$EventView_SaveCopyWithImpl(this._self, this._then);

  final EventView_Save _self;
  final $Res Function(EventView_Save) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? event = null,}) {
  return _then(EventView_Save(
event: null == event ? _self.event : event // ignore: cast_nullable_to_non_nullable
as SaveEventView,
  ));
}

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$SaveEventViewCopyWith<$Res> get event {
  
  return $SaveEventViewCopyWith<$Res>(_self.event, (value) {
    return _then(_self.copyWith(event: value));
  });
}
}

/// @nodoc


class EventView_CloseSaveSettled extends EventView {
  const EventView_CloseSaveSettled({required this.requestId}): super._();
  

 final  String requestId;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_CloseSaveSettledCopyWith<EventView_CloseSaveSettled> get copyWith => _$EventView_CloseSaveSettledCopyWithImpl<EventView_CloseSaveSettled>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_CloseSaveSettled&&(identical(other.requestId, requestId) || other.requestId == requestId));
}


@override
int get hashCode => Object.hash(runtimeType,requestId);

@override
String toString() {
  return 'EventView.closeSaveSettled(requestId: $requestId)';
}


}

/// @nodoc
abstract mixin class $EventView_CloseSaveSettledCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_CloseSaveSettledCopyWith(EventView_CloseSaveSettled value, $Res Function(EventView_CloseSaveSettled) _then) = _$EventView_CloseSaveSettledCopyWithImpl;
@useResult
$Res call({
 String requestId
});




}
/// @nodoc
class _$EventView_CloseSaveSettledCopyWithImpl<$Res>
    implements $EventView_CloseSaveSettledCopyWith<$Res> {
  _$EventView_CloseSaveSettledCopyWithImpl(this._self, this._then);

  final EventView_CloseSaveSettled _self;
  final $Res Function(EventView_CloseSaveSettled) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? requestId = null,}) {
  return _then(EventView_CloseSaveSettled(
requestId: null == requestId ? _self.requestId : requestId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class EventView_RecentSaveFailed extends EventView {
  const EventView_RecentSaveFailed(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_RecentSaveFailed);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.recentSaveFailed()';
}


}




/// @nodoc


class EventView_Created extends EventView {
  const EventView_Created(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_Created);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.created()';
}


}




/// @nodoc


class EventView_CreateFailed extends EventView {
  const EventView_CreateFailed({required this.error, this.keyFile}): super._();
  

 final  OpenErrorView error;
 final  CreatedKeyFileStateView? keyFile;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_CreateFailedCopyWith<EventView_CreateFailed> get copyWith => _$EventView_CreateFailedCopyWithImpl<EventView_CreateFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_CreateFailed&&(identical(other.error, error) || other.error == error)&&(identical(other.keyFile, keyFile) || other.keyFile == keyFile));
}


@override
int get hashCode => Object.hash(runtimeType,error,keyFile);

@override
String toString() {
  return 'EventView.createFailed(error: $error, keyFile: $keyFile)';
}


}

/// @nodoc
abstract mixin class $EventView_CreateFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_CreateFailedCopyWith(EventView_CreateFailed value, $Res Function(EventView_CreateFailed) _then) = _$EventView_CreateFailedCopyWithImpl;
@useResult
$Res call({
 OpenErrorView error, CreatedKeyFileStateView? keyFile
});


$CreatedKeyFileStateViewCopyWith<$Res>? get keyFile;

}
/// @nodoc
class _$EventView_CreateFailedCopyWithImpl<$Res>
    implements $EventView_CreateFailedCopyWith<$Res> {
  _$EventView_CreateFailedCopyWithImpl(this._self, this._then);

  final EventView_CreateFailed _self;
  final $Res Function(EventView_CreateFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,Object? keyFile = freezed,}) {
  return _then(EventView_CreateFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as OpenErrorView,keyFile: freezed == keyFile ? _self.keyFile : keyFile // ignore: cast_nullable_to_non_nullable
as CreatedKeyFileStateView?,
  ));
}

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$CreatedKeyFileStateViewCopyWith<$Res>? get keyFile {
    if (_self.keyFile == null) {
    return null;
  }

  return $CreatedKeyFileStateViewCopyWith<$Res>(_self.keyFile!, (value) {
    return _then(_self.copyWith(keyFile: value));
  });
}
}

/// @nodoc


class EventView_QuickUnlockEnabled extends EventView {
  const EventView_QuickUnlockEnabled(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_QuickUnlockEnabled);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.quickUnlockEnabled()';
}


}




/// @nodoc


class EventView_QuickUnlockEnableFailed extends EventView {
  const EventView_QuickUnlockEnableFailed({required this.error}): super._();
  

 final  QuickUnlockErrorView error;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_QuickUnlockEnableFailedCopyWith<EventView_QuickUnlockEnableFailed> get copyWith => _$EventView_QuickUnlockEnableFailedCopyWithImpl<EventView_QuickUnlockEnableFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_QuickUnlockEnableFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'EventView.quickUnlockEnableFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $EventView_QuickUnlockEnableFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_QuickUnlockEnableFailedCopyWith(EventView_QuickUnlockEnableFailed value, $Res Function(EventView_QuickUnlockEnableFailed) _then) = _$EventView_QuickUnlockEnableFailedCopyWithImpl;
@useResult
$Res call({
 QuickUnlockErrorView error
});




}
/// @nodoc
class _$EventView_QuickUnlockEnableFailedCopyWithImpl<$Res>
    implements $EventView_QuickUnlockEnableFailedCopyWith<$Res> {
  _$EventView_QuickUnlockEnableFailedCopyWithImpl(this._self, this._then);

  final EventView_QuickUnlockEnableFailed _self;
  final $Res Function(EventView_QuickUnlockEnableFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(EventView_QuickUnlockEnableFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as QuickUnlockErrorView,
  ));
}


}

/// @nodoc


class EventView_QuickUnlockDisabled extends EventView {
  const EventView_QuickUnlockDisabled(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_QuickUnlockDisabled);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'EventView.quickUnlockDisabled()';
}


}




/// @nodoc


class EventView_QuickUnlockFailed extends EventView {
  const EventView_QuickUnlockFailed({required this.error}): super._();
  

 final  QuickUnlockErrorView error;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventView_QuickUnlockFailedCopyWith<EventView_QuickUnlockFailed> get copyWith => _$EventView_QuickUnlockFailedCopyWithImpl<EventView_QuickUnlockFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is EventView_QuickUnlockFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'EventView.quickUnlockFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $EventView_QuickUnlockFailedCopyWith<$Res> implements $EventViewCopyWith<$Res> {
  factory $EventView_QuickUnlockFailedCopyWith(EventView_QuickUnlockFailed value, $Res Function(EventView_QuickUnlockFailed) _then) = _$EventView_QuickUnlockFailedCopyWithImpl;
@useResult
$Res call({
 QuickUnlockErrorView error
});




}
/// @nodoc
class _$EventView_QuickUnlockFailedCopyWithImpl<$Res>
    implements $EventView_QuickUnlockFailedCopyWith<$Res> {
  _$EventView_QuickUnlockFailedCopyWithImpl(this._self, this._then);

  final EventView_QuickUnlockFailed _self;
  final $Res Function(EventView_QuickUnlockFailed) _then;

/// Create a copy of EventView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(EventView_QuickUnlockFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as QuickUnlockErrorView,
  ));
}


}

/// @nodoc
mixin _$OutcomeInput {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'OutcomeInput()';
}


}

/// @nodoc
class $OutcomeInputCopyWith<$Res>  {
$OutcomeInputCopyWith(OutcomeInput _, $Res Function(OutcomeInput) __);
}


/// Adds pattern-matching-related methods to [OutcomeInput].
extension OutcomeInputPatterns on OutcomeInput {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( OutcomeInput_OpenFilePicked value)?  openFilePicked,TResult Function( OutcomeInput_SaveFilePicked value)?  saveFilePicked,TResult Function( OutcomeInput_LocalIpcListening value)?  localIpcListening,TResult Function( OutcomeInput_LocalIpcStopped value)?  localIpcStopped,TResult Function( OutcomeInput_LocalIpcSent value)?  localIpcSent,TResult Function( OutcomeInput_LocalIpcClosed value)?  localIpcClosed,TResult Function( OutcomeInput_ReferenceCreated value)?  referenceCreated,TResult Function( OutcomeInput_FileRead value)?  fileRead,TResult Function( OutcomeInput_FileReplaced value)?  fileReplaced,TResult Function( OutcomeInput_NewFileWritten value)?  newFileWritten,TResult Function( OutcomeInput_KeychainStored value)?  keychainStored,TResult Function( OutcomeInput_KeychainRead value)?  keychainRead,TResult Function( OutcomeInput_KeychainDeleted value)?  keychainDeleted,TResult Function( OutcomeInput_KeychainListed value)?  keychainListed,TResult Function( OutcomeInput_BiometricCapability value)?  biometricCapability,TResult Function( OutcomeInput_ClipboardImageRead value)?  clipboardImageRead,TResult Function( OutcomeInput_ScreenImageCaptured value)?  screenImageCaptured,TResult Function( OutcomeInput_PhotoImagePicked value)?  photoImagePicked,TResult Function( OutcomeInput_CameraImageCaptured value)?  cameraImageCaptured,TResult Function( OutcomeInput_ClipboardWritten value)?  clipboardWritten,TResult Function( OutcomeInput_ClipboardCleared value)?  clipboardCleared,TResult Function( OutcomeInput_UrlOpened value)?  urlOpened,TResult Function( OutcomeInput_WebAuthOpened value)?  webAuthOpened,TResult Function( OutcomeInput_Woke value)?  woke,required TResult orElse(),}){
final _that = this;
switch (_that) {
case OutcomeInput_OpenFilePicked() when openFilePicked != null:
return openFilePicked(_that);case OutcomeInput_SaveFilePicked() when saveFilePicked != null:
return saveFilePicked(_that);case OutcomeInput_LocalIpcListening() when localIpcListening != null:
return localIpcListening(_that);case OutcomeInput_LocalIpcStopped() when localIpcStopped != null:
return localIpcStopped(_that);case OutcomeInput_LocalIpcSent() when localIpcSent != null:
return localIpcSent(_that);case OutcomeInput_LocalIpcClosed() when localIpcClosed != null:
return localIpcClosed(_that);case OutcomeInput_ReferenceCreated() when referenceCreated != null:
return referenceCreated(_that);case OutcomeInput_FileRead() when fileRead != null:
return fileRead(_that);case OutcomeInput_FileReplaced() when fileReplaced != null:
return fileReplaced(_that);case OutcomeInput_NewFileWritten() when newFileWritten != null:
return newFileWritten(_that);case OutcomeInput_KeychainStored() when keychainStored != null:
return keychainStored(_that);case OutcomeInput_KeychainRead() when keychainRead != null:
return keychainRead(_that);case OutcomeInput_KeychainDeleted() when keychainDeleted != null:
return keychainDeleted(_that);case OutcomeInput_KeychainListed() when keychainListed != null:
return keychainListed(_that);case OutcomeInput_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that);case OutcomeInput_ClipboardImageRead() when clipboardImageRead != null:
return clipboardImageRead(_that);case OutcomeInput_ScreenImageCaptured() when screenImageCaptured != null:
return screenImageCaptured(_that);case OutcomeInput_PhotoImagePicked() when photoImagePicked != null:
return photoImagePicked(_that);case OutcomeInput_CameraImageCaptured() when cameraImageCaptured != null:
return cameraImageCaptured(_that);case OutcomeInput_ClipboardWritten() when clipboardWritten != null:
return clipboardWritten(_that);case OutcomeInput_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared(_that);case OutcomeInput_UrlOpened() when urlOpened != null:
return urlOpened(_that);case OutcomeInput_WebAuthOpened() when webAuthOpened != null:
return webAuthOpened(_that);case OutcomeInput_Woke() when woke != null:
return woke(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( OutcomeInput_OpenFilePicked value)  openFilePicked,required TResult Function( OutcomeInput_SaveFilePicked value)  saveFilePicked,required TResult Function( OutcomeInput_LocalIpcListening value)  localIpcListening,required TResult Function( OutcomeInput_LocalIpcStopped value)  localIpcStopped,required TResult Function( OutcomeInput_LocalIpcSent value)  localIpcSent,required TResult Function( OutcomeInput_LocalIpcClosed value)  localIpcClosed,required TResult Function( OutcomeInput_ReferenceCreated value)  referenceCreated,required TResult Function( OutcomeInput_FileRead value)  fileRead,required TResult Function( OutcomeInput_FileReplaced value)  fileReplaced,required TResult Function( OutcomeInput_NewFileWritten value)  newFileWritten,required TResult Function( OutcomeInput_KeychainStored value)  keychainStored,required TResult Function( OutcomeInput_KeychainRead value)  keychainRead,required TResult Function( OutcomeInput_KeychainDeleted value)  keychainDeleted,required TResult Function( OutcomeInput_KeychainListed value)  keychainListed,required TResult Function( OutcomeInput_BiometricCapability value)  biometricCapability,required TResult Function( OutcomeInput_ClipboardImageRead value)  clipboardImageRead,required TResult Function( OutcomeInput_ScreenImageCaptured value)  screenImageCaptured,required TResult Function( OutcomeInput_PhotoImagePicked value)  photoImagePicked,required TResult Function( OutcomeInput_CameraImageCaptured value)  cameraImageCaptured,required TResult Function( OutcomeInput_ClipboardWritten value)  clipboardWritten,required TResult Function( OutcomeInput_ClipboardCleared value)  clipboardCleared,required TResult Function( OutcomeInput_UrlOpened value)  urlOpened,required TResult Function( OutcomeInput_WebAuthOpened value)  webAuthOpened,required TResult Function( OutcomeInput_Woke value)  woke,}){
final _that = this;
switch (_that) {
case OutcomeInput_OpenFilePicked():
return openFilePicked(_that);case OutcomeInput_SaveFilePicked():
return saveFilePicked(_that);case OutcomeInput_LocalIpcListening():
return localIpcListening(_that);case OutcomeInput_LocalIpcStopped():
return localIpcStopped(_that);case OutcomeInput_LocalIpcSent():
return localIpcSent(_that);case OutcomeInput_LocalIpcClosed():
return localIpcClosed(_that);case OutcomeInput_ReferenceCreated():
return referenceCreated(_that);case OutcomeInput_FileRead():
return fileRead(_that);case OutcomeInput_FileReplaced():
return fileReplaced(_that);case OutcomeInput_NewFileWritten():
return newFileWritten(_that);case OutcomeInput_KeychainStored():
return keychainStored(_that);case OutcomeInput_KeychainRead():
return keychainRead(_that);case OutcomeInput_KeychainDeleted():
return keychainDeleted(_that);case OutcomeInput_KeychainListed():
return keychainListed(_that);case OutcomeInput_BiometricCapability():
return biometricCapability(_that);case OutcomeInput_ClipboardImageRead():
return clipboardImageRead(_that);case OutcomeInput_ScreenImageCaptured():
return screenImageCaptured(_that);case OutcomeInput_PhotoImagePicked():
return photoImagePicked(_that);case OutcomeInput_CameraImageCaptured():
return cameraImageCaptured(_that);case OutcomeInput_ClipboardWritten():
return clipboardWritten(_that);case OutcomeInput_ClipboardCleared():
return clipboardCleared(_that);case OutcomeInput_UrlOpened():
return urlOpened(_that);case OutcomeInput_WebAuthOpened():
return webAuthOpened(_that);case OutcomeInput_Woke():
return woke(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( OutcomeInput_OpenFilePicked value)?  openFilePicked,TResult? Function( OutcomeInput_SaveFilePicked value)?  saveFilePicked,TResult? Function( OutcomeInput_LocalIpcListening value)?  localIpcListening,TResult? Function( OutcomeInput_LocalIpcStopped value)?  localIpcStopped,TResult? Function( OutcomeInput_LocalIpcSent value)?  localIpcSent,TResult? Function( OutcomeInput_LocalIpcClosed value)?  localIpcClosed,TResult? Function( OutcomeInput_ReferenceCreated value)?  referenceCreated,TResult? Function( OutcomeInput_FileRead value)?  fileRead,TResult? Function( OutcomeInput_FileReplaced value)?  fileReplaced,TResult? Function( OutcomeInput_NewFileWritten value)?  newFileWritten,TResult? Function( OutcomeInput_KeychainStored value)?  keychainStored,TResult? Function( OutcomeInput_KeychainRead value)?  keychainRead,TResult? Function( OutcomeInput_KeychainDeleted value)?  keychainDeleted,TResult? Function( OutcomeInput_KeychainListed value)?  keychainListed,TResult? Function( OutcomeInput_BiometricCapability value)?  biometricCapability,TResult? Function( OutcomeInput_ClipboardImageRead value)?  clipboardImageRead,TResult? Function( OutcomeInput_ScreenImageCaptured value)?  screenImageCaptured,TResult? Function( OutcomeInput_PhotoImagePicked value)?  photoImagePicked,TResult? Function( OutcomeInput_CameraImageCaptured value)?  cameraImageCaptured,TResult? Function( OutcomeInput_ClipboardWritten value)?  clipboardWritten,TResult? Function( OutcomeInput_ClipboardCleared value)?  clipboardCleared,TResult? Function( OutcomeInput_UrlOpened value)?  urlOpened,TResult? Function( OutcomeInput_WebAuthOpened value)?  webAuthOpened,TResult? Function( OutcomeInput_Woke value)?  woke,}){
final _that = this;
switch (_that) {
case OutcomeInput_OpenFilePicked() when openFilePicked != null:
return openFilePicked(_that);case OutcomeInput_SaveFilePicked() when saveFilePicked != null:
return saveFilePicked(_that);case OutcomeInput_LocalIpcListening() when localIpcListening != null:
return localIpcListening(_that);case OutcomeInput_LocalIpcStopped() when localIpcStopped != null:
return localIpcStopped(_that);case OutcomeInput_LocalIpcSent() when localIpcSent != null:
return localIpcSent(_that);case OutcomeInput_LocalIpcClosed() when localIpcClosed != null:
return localIpcClosed(_that);case OutcomeInput_ReferenceCreated() when referenceCreated != null:
return referenceCreated(_that);case OutcomeInput_FileRead() when fileRead != null:
return fileRead(_that);case OutcomeInput_FileReplaced() when fileReplaced != null:
return fileReplaced(_that);case OutcomeInput_NewFileWritten() when newFileWritten != null:
return newFileWritten(_that);case OutcomeInput_KeychainStored() when keychainStored != null:
return keychainStored(_that);case OutcomeInput_KeychainRead() when keychainRead != null:
return keychainRead(_that);case OutcomeInput_KeychainDeleted() when keychainDeleted != null:
return keychainDeleted(_that);case OutcomeInput_KeychainListed() when keychainListed != null:
return keychainListed(_that);case OutcomeInput_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that);case OutcomeInput_ClipboardImageRead() when clipboardImageRead != null:
return clipboardImageRead(_that);case OutcomeInput_ScreenImageCaptured() when screenImageCaptured != null:
return screenImageCaptured(_that);case OutcomeInput_PhotoImagePicked() when photoImagePicked != null:
return photoImagePicked(_that);case OutcomeInput_CameraImageCaptured() when cameraImageCaptured != null:
return cameraImageCaptured(_that);case OutcomeInput_ClipboardWritten() when clipboardWritten != null:
return clipboardWritten(_that);case OutcomeInput_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared(_that);case OutcomeInput_UrlOpened() when urlOpened != null:
return urlOpened(_that);case OutcomeInput_WebAuthOpened() when webAuthOpened != null:
return webAuthOpened(_that);case OutcomeInput_Woke() when woke != null:
return woke(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( BigInt token,  FileSelectionView? file,  FileErrorView? error,  SystemErrorView? systemError)?  openFilePicked,TResult Function( BigInt token,  SaveGrantView? grant,  FileErrorView? error,  SystemErrorView? systemError)?  saveFilePicked,TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcListening,TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcStopped,TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcSent,TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcClosed,TResult Function( BigInt token,  FileSelectionView? file,  FileErrorView? error,  SystemErrorView? systemError)?  referenceCreated,TResult Function( BigInt token,  FileReadView? read,  FileErrorView? error,  SystemErrorView? systemError)?  fileRead,TResult Function( BigInt token,  FileIdentityView? identity,  FileErrorView? error,  SystemErrorView? systemError)?  fileReplaced,TResult Function( BigInt token,  CreatedFileView? created,  FileErrorView? error,  SystemErrorView? systemError)?  newFileWritten,TResult Function( BigInt token,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainStored,TResult Function( BigInt token,  Uint8List? bytes,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainRead,TResult Function( BigInt token,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainDeleted,TResult Function( BigInt token,  List<String>? accounts,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainListed,TResult Function( BigInt token,  BiometricMethod? method)?  biometricCapability,TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  clipboardImageRead,TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  screenImageCaptured,TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  photoImagePicked,TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  cameraImageCaptured,TResult Function( BigInt token,  String? clipboardToken)?  clipboardWritten,TResult Function( BigInt token,  ClipboardClearResultView result,  SystemErrorView? systemError)?  clipboardCleared,TResult Function( BigInt token,  bool opened)?  urlOpened,TResult Function( BigInt token,  String? callbackUrl,  WebAuthErrorView? error,  SystemErrorView? systemError)?  webAuthOpened,TResult Function()?  woke,required TResult orElse(),}) {final _that = this;
switch (_that) {
case OutcomeInput_OpenFilePicked() when openFilePicked != null:
return openFilePicked(_that.token,_that.file,_that.error,_that.systemError);case OutcomeInput_SaveFilePicked() when saveFilePicked != null:
return saveFilePicked(_that.token,_that.grant,_that.error,_that.systemError);case OutcomeInput_LocalIpcListening() when localIpcListening != null:
return localIpcListening(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcStopped() when localIpcStopped != null:
return localIpcStopped(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcSent() when localIpcSent != null:
return localIpcSent(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcClosed() when localIpcClosed != null:
return localIpcClosed(_that.token,_that.error,_that.systemError);case OutcomeInput_ReferenceCreated() when referenceCreated != null:
return referenceCreated(_that.token,_that.file,_that.error,_that.systemError);case OutcomeInput_FileRead() when fileRead != null:
return fileRead(_that.token,_that.read,_that.error,_that.systemError);case OutcomeInput_FileReplaced() when fileReplaced != null:
return fileReplaced(_that.token,_that.identity,_that.error,_that.systemError);case OutcomeInput_NewFileWritten() when newFileWritten != null:
return newFileWritten(_that.token,_that.created,_that.error,_that.systemError);case OutcomeInput_KeychainStored() when keychainStored != null:
return keychainStored(_that.token,_that.error,_that.systemError);case OutcomeInput_KeychainRead() when keychainRead != null:
return keychainRead(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_KeychainDeleted() when keychainDeleted != null:
return keychainDeleted(_that.token,_that.error,_that.systemError);case OutcomeInput_KeychainListed() when keychainListed != null:
return keychainListed(_that.token,_that.accounts,_that.error,_that.systemError);case OutcomeInput_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that.token,_that.method);case OutcomeInput_ClipboardImageRead() when clipboardImageRead != null:
return clipboardImageRead(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_ScreenImageCaptured() when screenImageCaptured != null:
return screenImageCaptured(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_PhotoImagePicked() when photoImagePicked != null:
return photoImagePicked(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_CameraImageCaptured() when cameraImageCaptured != null:
return cameraImageCaptured(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_ClipboardWritten() when clipboardWritten != null:
return clipboardWritten(_that.token,_that.clipboardToken);case OutcomeInput_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared(_that.token,_that.result,_that.systemError);case OutcomeInput_UrlOpened() when urlOpened != null:
return urlOpened(_that.token,_that.opened);case OutcomeInput_WebAuthOpened() when webAuthOpened != null:
return webAuthOpened(_that.token,_that.callbackUrl,_that.error,_that.systemError);case OutcomeInput_Woke() when woke != null:
return woke();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( BigInt token,  FileSelectionView? file,  FileErrorView? error,  SystemErrorView? systemError)  openFilePicked,required TResult Function( BigInt token,  SaveGrantView? grant,  FileErrorView? error,  SystemErrorView? systemError)  saveFilePicked,required TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)  localIpcListening,required TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)  localIpcStopped,required TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)  localIpcSent,required TResult Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)  localIpcClosed,required TResult Function( BigInt token,  FileSelectionView? file,  FileErrorView? error,  SystemErrorView? systemError)  referenceCreated,required TResult Function( BigInt token,  FileReadView? read,  FileErrorView? error,  SystemErrorView? systemError)  fileRead,required TResult Function( BigInt token,  FileIdentityView? identity,  FileErrorView? error,  SystemErrorView? systemError)  fileReplaced,required TResult Function( BigInt token,  CreatedFileView? created,  FileErrorView? error,  SystemErrorView? systemError)  newFileWritten,required TResult Function( BigInt token,  KeychainErrorView? error,  SystemErrorView? systemError)  keychainStored,required TResult Function( BigInt token,  Uint8List? bytes,  KeychainErrorView? error,  SystemErrorView? systemError)  keychainRead,required TResult Function( BigInt token,  KeychainErrorView? error,  SystemErrorView? systemError)  keychainDeleted,required TResult Function( BigInt token,  List<String>? accounts,  KeychainErrorView? error,  SystemErrorView? systemError)  keychainListed,required TResult Function( BigInt token,  BiometricMethod? method)  biometricCapability,required TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)  clipboardImageRead,required TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)  screenImageCaptured,required TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)  photoImagePicked,required TResult Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)  cameraImageCaptured,required TResult Function( BigInt token,  String? clipboardToken)  clipboardWritten,required TResult Function( BigInt token,  ClipboardClearResultView result,  SystemErrorView? systemError)  clipboardCleared,required TResult Function( BigInt token,  bool opened)  urlOpened,required TResult Function( BigInt token,  String? callbackUrl,  WebAuthErrorView? error,  SystemErrorView? systemError)  webAuthOpened,required TResult Function()  woke,}) {final _that = this;
switch (_that) {
case OutcomeInput_OpenFilePicked():
return openFilePicked(_that.token,_that.file,_that.error,_that.systemError);case OutcomeInput_SaveFilePicked():
return saveFilePicked(_that.token,_that.grant,_that.error,_that.systemError);case OutcomeInput_LocalIpcListening():
return localIpcListening(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcStopped():
return localIpcStopped(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcSent():
return localIpcSent(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcClosed():
return localIpcClosed(_that.token,_that.error,_that.systemError);case OutcomeInput_ReferenceCreated():
return referenceCreated(_that.token,_that.file,_that.error,_that.systemError);case OutcomeInput_FileRead():
return fileRead(_that.token,_that.read,_that.error,_that.systemError);case OutcomeInput_FileReplaced():
return fileReplaced(_that.token,_that.identity,_that.error,_that.systemError);case OutcomeInput_NewFileWritten():
return newFileWritten(_that.token,_that.created,_that.error,_that.systemError);case OutcomeInput_KeychainStored():
return keychainStored(_that.token,_that.error,_that.systemError);case OutcomeInput_KeychainRead():
return keychainRead(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_KeychainDeleted():
return keychainDeleted(_that.token,_that.error,_that.systemError);case OutcomeInput_KeychainListed():
return keychainListed(_that.token,_that.accounts,_that.error,_that.systemError);case OutcomeInput_BiometricCapability():
return biometricCapability(_that.token,_that.method);case OutcomeInput_ClipboardImageRead():
return clipboardImageRead(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_ScreenImageCaptured():
return screenImageCaptured(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_PhotoImagePicked():
return photoImagePicked(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_CameraImageCaptured():
return cameraImageCaptured(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_ClipboardWritten():
return clipboardWritten(_that.token,_that.clipboardToken);case OutcomeInput_ClipboardCleared():
return clipboardCleared(_that.token,_that.result,_that.systemError);case OutcomeInput_UrlOpened():
return urlOpened(_that.token,_that.opened);case OutcomeInput_WebAuthOpened():
return webAuthOpened(_that.token,_that.callbackUrl,_that.error,_that.systemError);case OutcomeInput_Woke():
return woke();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( BigInt token,  FileSelectionView? file,  FileErrorView? error,  SystemErrorView? systemError)?  openFilePicked,TResult? Function( BigInt token,  SaveGrantView? grant,  FileErrorView? error,  SystemErrorView? systemError)?  saveFilePicked,TResult? Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcListening,TResult? Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcStopped,TResult? Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcSent,TResult? Function( BigInt token,  FileErrorView? error,  SystemErrorView? systemError)?  localIpcClosed,TResult? Function( BigInt token,  FileSelectionView? file,  FileErrorView? error,  SystemErrorView? systemError)?  referenceCreated,TResult? Function( BigInt token,  FileReadView? read,  FileErrorView? error,  SystemErrorView? systemError)?  fileRead,TResult? Function( BigInt token,  FileIdentityView? identity,  FileErrorView? error,  SystemErrorView? systemError)?  fileReplaced,TResult? Function( BigInt token,  CreatedFileView? created,  FileErrorView? error,  SystemErrorView? systemError)?  newFileWritten,TResult? Function( BigInt token,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainStored,TResult? Function( BigInt token,  Uint8List? bytes,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainRead,TResult? Function( BigInt token,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainDeleted,TResult? Function( BigInt token,  List<String>? accounts,  KeychainErrorView? error,  SystemErrorView? systemError)?  keychainListed,TResult? Function( BigInt token,  BiometricMethod? method)?  biometricCapability,TResult? Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  clipboardImageRead,TResult? Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  screenImageCaptured,TResult? Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  photoImagePicked,TResult? Function( BigInt token,  Uint8List? bytes,  ImageReadErrorView? error,  SystemErrorView? systemError)?  cameraImageCaptured,TResult? Function( BigInt token,  String? clipboardToken)?  clipboardWritten,TResult? Function( BigInt token,  ClipboardClearResultView result,  SystemErrorView? systemError)?  clipboardCleared,TResult? Function( BigInt token,  bool opened)?  urlOpened,TResult? Function( BigInt token,  String? callbackUrl,  WebAuthErrorView? error,  SystemErrorView? systemError)?  webAuthOpened,TResult? Function()?  woke,}) {final _that = this;
switch (_that) {
case OutcomeInput_OpenFilePicked() when openFilePicked != null:
return openFilePicked(_that.token,_that.file,_that.error,_that.systemError);case OutcomeInput_SaveFilePicked() when saveFilePicked != null:
return saveFilePicked(_that.token,_that.grant,_that.error,_that.systemError);case OutcomeInput_LocalIpcListening() when localIpcListening != null:
return localIpcListening(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcStopped() when localIpcStopped != null:
return localIpcStopped(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcSent() when localIpcSent != null:
return localIpcSent(_that.token,_that.error,_that.systemError);case OutcomeInput_LocalIpcClosed() when localIpcClosed != null:
return localIpcClosed(_that.token,_that.error,_that.systemError);case OutcomeInput_ReferenceCreated() when referenceCreated != null:
return referenceCreated(_that.token,_that.file,_that.error,_that.systemError);case OutcomeInput_FileRead() when fileRead != null:
return fileRead(_that.token,_that.read,_that.error,_that.systemError);case OutcomeInput_FileReplaced() when fileReplaced != null:
return fileReplaced(_that.token,_that.identity,_that.error,_that.systemError);case OutcomeInput_NewFileWritten() when newFileWritten != null:
return newFileWritten(_that.token,_that.created,_that.error,_that.systemError);case OutcomeInput_KeychainStored() when keychainStored != null:
return keychainStored(_that.token,_that.error,_that.systemError);case OutcomeInput_KeychainRead() when keychainRead != null:
return keychainRead(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_KeychainDeleted() when keychainDeleted != null:
return keychainDeleted(_that.token,_that.error,_that.systemError);case OutcomeInput_KeychainListed() when keychainListed != null:
return keychainListed(_that.token,_that.accounts,_that.error,_that.systemError);case OutcomeInput_BiometricCapability() when biometricCapability != null:
return biometricCapability(_that.token,_that.method);case OutcomeInput_ClipboardImageRead() when clipboardImageRead != null:
return clipboardImageRead(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_ScreenImageCaptured() when screenImageCaptured != null:
return screenImageCaptured(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_PhotoImagePicked() when photoImagePicked != null:
return photoImagePicked(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_CameraImageCaptured() when cameraImageCaptured != null:
return cameraImageCaptured(_that.token,_that.bytes,_that.error,_that.systemError);case OutcomeInput_ClipboardWritten() when clipboardWritten != null:
return clipboardWritten(_that.token,_that.clipboardToken);case OutcomeInput_ClipboardCleared() when clipboardCleared != null:
return clipboardCleared(_that.token,_that.result,_that.systemError);case OutcomeInput_UrlOpened() when urlOpened != null:
return urlOpened(_that.token,_that.opened);case OutcomeInput_WebAuthOpened() when webAuthOpened != null:
return webAuthOpened(_that.token,_that.callbackUrl,_that.error,_that.systemError);case OutcomeInput_Woke() when woke != null:
return woke();case _:
  return null;

}
}

}

/// @nodoc


class OutcomeInput_OpenFilePicked extends OutcomeInput {
  const OutcomeInput_OpenFilePicked({required this.token, this.file, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileSelectionView? file;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_OpenFilePickedCopyWith<OutcomeInput_OpenFilePicked> get copyWith => _$OutcomeInput_OpenFilePickedCopyWithImpl<OutcomeInput_OpenFilePicked>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_OpenFilePicked&&(identical(other.token, token) || other.token == token)&&(identical(other.file, file) || other.file == file)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,file,error,systemError);

@override
String toString() {
  return 'OutcomeInput.openFilePicked(token: $token, file: $file, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_OpenFilePickedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_OpenFilePickedCopyWith(OutcomeInput_OpenFilePicked value, $Res Function(OutcomeInput_OpenFilePicked) _then) = _$OutcomeInput_OpenFilePickedCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileSelectionView? file, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_OpenFilePickedCopyWithImpl<$Res>
    implements $OutcomeInput_OpenFilePickedCopyWith<$Res> {
  _$OutcomeInput_OpenFilePickedCopyWithImpl(this._self, this._then);

  final OutcomeInput_OpenFilePicked _self;
  final $Res Function(OutcomeInput_OpenFilePicked) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? file = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_OpenFilePicked(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,file: freezed == file ? _self.file : file // ignore: cast_nullable_to_non_nullable
as FileSelectionView?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_SaveFilePicked extends OutcomeInput {
  const OutcomeInput_SaveFilePicked({required this.token, this.grant, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  SaveGrantView? grant;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_SaveFilePickedCopyWith<OutcomeInput_SaveFilePicked> get copyWith => _$OutcomeInput_SaveFilePickedCopyWithImpl<OutcomeInput_SaveFilePicked>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_SaveFilePicked&&(identical(other.token, token) || other.token == token)&&(identical(other.grant, grant) || other.grant == grant)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,grant,error,systemError);

@override
String toString() {
  return 'OutcomeInput.saveFilePicked(token: $token, grant: $grant, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_SaveFilePickedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_SaveFilePickedCopyWith(OutcomeInput_SaveFilePicked value, $Res Function(OutcomeInput_SaveFilePicked) _then) = _$OutcomeInput_SaveFilePickedCopyWithImpl;
@useResult
$Res call({
 BigInt token, SaveGrantView? grant, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_SaveFilePickedCopyWithImpl<$Res>
    implements $OutcomeInput_SaveFilePickedCopyWith<$Res> {
  _$OutcomeInput_SaveFilePickedCopyWithImpl(this._self, this._then);

  final OutcomeInput_SaveFilePicked _self;
  final $Res Function(OutcomeInput_SaveFilePicked) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? grant = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_SaveFilePicked(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,grant: freezed == grant ? _self.grant : grant // ignore: cast_nullable_to_non_nullable
as SaveGrantView?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_LocalIpcListening extends OutcomeInput {
  const OutcomeInput_LocalIpcListening({required this.token, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_LocalIpcListeningCopyWith<OutcomeInput_LocalIpcListening> get copyWith => _$OutcomeInput_LocalIpcListeningCopyWithImpl<OutcomeInput_LocalIpcListening>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_LocalIpcListening&&(identical(other.token, token) || other.token == token)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,error,systemError);

@override
String toString() {
  return 'OutcomeInput.localIpcListening(token: $token, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_LocalIpcListeningCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_LocalIpcListeningCopyWith(OutcomeInput_LocalIpcListening value, $Res Function(OutcomeInput_LocalIpcListening) _then) = _$OutcomeInput_LocalIpcListeningCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_LocalIpcListeningCopyWithImpl<$Res>
    implements $OutcomeInput_LocalIpcListeningCopyWith<$Res> {
  _$OutcomeInput_LocalIpcListeningCopyWithImpl(this._self, this._then);

  final OutcomeInput_LocalIpcListening _self;
  final $Res Function(OutcomeInput_LocalIpcListening) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_LocalIpcListening(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_LocalIpcStopped extends OutcomeInput {
  const OutcomeInput_LocalIpcStopped({required this.token, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_LocalIpcStoppedCopyWith<OutcomeInput_LocalIpcStopped> get copyWith => _$OutcomeInput_LocalIpcStoppedCopyWithImpl<OutcomeInput_LocalIpcStopped>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_LocalIpcStopped&&(identical(other.token, token) || other.token == token)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,error,systemError);

@override
String toString() {
  return 'OutcomeInput.localIpcStopped(token: $token, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_LocalIpcStoppedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_LocalIpcStoppedCopyWith(OutcomeInput_LocalIpcStopped value, $Res Function(OutcomeInput_LocalIpcStopped) _then) = _$OutcomeInput_LocalIpcStoppedCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_LocalIpcStoppedCopyWithImpl<$Res>
    implements $OutcomeInput_LocalIpcStoppedCopyWith<$Res> {
  _$OutcomeInput_LocalIpcStoppedCopyWithImpl(this._self, this._then);

  final OutcomeInput_LocalIpcStopped _self;
  final $Res Function(OutcomeInput_LocalIpcStopped) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_LocalIpcStopped(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_LocalIpcSent extends OutcomeInput {
  const OutcomeInput_LocalIpcSent({required this.token, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_LocalIpcSentCopyWith<OutcomeInput_LocalIpcSent> get copyWith => _$OutcomeInput_LocalIpcSentCopyWithImpl<OutcomeInput_LocalIpcSent>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_LocalIpcSent&&(identical(other.token, token) || other.token == token)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,error,systemError);

@override
String toString() {
  return 'OutcomeInput.localIpcSent(token: $token, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_LocalIpcSentCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_LocalIpcSentCopyWith(OutcomeInput_LocalIpcSent value, $Res Function(OutcomeInput_LocalIpcSent) _then) = _$OutcomeInput_LocalIpcSentCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_LocalIpcSentCopyWithImpl<$Res>
    implements $OutcomeInput_LocalIpcSentCopyWith<$Res> {
  _$OutcomeInput_LocalIpcSentCopyWithImpl(this._self, this._then);

  final OutcomeInput_LocalIpcSent _self;
  final $Res Function(OutcomeInput_LocalIpcSent) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_LocalIpcSent(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_LocalIpcClosed extends OutcomeInput {
  const OutcomeInput_LocalIpcClosed({required this.token, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_LocalIpcClosedCopyWith<OutcomeInput_LocalIpcClosed> get copyWith => _$OutcomeInput_LocalIpcClosedCopyWithImpl<OutcomeInput_LocalIpcClosed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_LocalIpcClosed&&(identical(other.token, token) || other.token == token)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,error,systemError);

@override
String toString() {
  return 'OutcomeInput.localIpcClosed(token: $token, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_LocalIpcClosedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_LocalIpcClosedCopyWith(OutcomeInput_LocalIpcClosed value, $Res Function(OutcomeInput_LocalIpcClosed) _then) = _$OutcomeInput_LocalIpcClosedCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_LocalIpcClosedCopyWithImpl<$Res>
    implements $OutcomeInput_LocalIpcClosedCopyWith<$Res> {
  _$OutcomeInput_LocalIpcClosedCopyWithImpl(this._self, this._then);

  final OutcomeInput_LocalIpcClosed _self;
  final $Res Function(OutcomeInput_LocalIpcClosed) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_LocalIpcClosed(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_ReferenceCreated extends OutcomeInput {
  const OutcomeInput_ReferenceCreated({required this.token, this.file, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileSelectionView? file;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_ReferenceCreatedCopyWith<OutcomeInput_ReferenceCreated> get copyWith => _$OutcomeInput_ReferenceCreatedCopyWithImpl<OutcomeInput_ReferenceCreated>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_ReferenceCreated&&(identical(other.token, token) || other.token == token)&&(identical(other.file, file) || other.file == file)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,file,error,systemError);

@override
String toString() {
  return 'OutcomeInput.referenceCreated(token: $token, file: $file, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_ReferenceCreatedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_ReferenceCreatedCopyWith(OutcomeInput_ReferenceCreated value, $Res Function(OutcomeInput_ReferenceCreated) _then) = _$OutcomeInput_ReferenceCreatedCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileSelectionView? file, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_ReferenceCreatedCopyWithImpl<$Res>
    implements $OutcomeInput_ReferenceCreatedCopyWith<$Res> {
  _$OutcomeInput_ReferenceCreatedCopyWithImpl(this._self, this._then);

  final OutcomeInput_ReferenceCreated _self;
  final $Res Function(OutcomeInput_ReferenceCreated) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? file = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_ReferenceCreated(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,file: freezed == file ? _self.file : file // ignore: cast_nullable_to_non_nullable
as FileSelectionView?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_FileRead extends OutcomeInput {
  const OutcomeInput_FileRead({required this.token, this.read, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileReadView? read;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_FileReadCopyWith<OutcomeInput_FileRead> get copyWith => _$OutcomeInput_FileReadCopyWithImpl<OutcomeInput_FileRead>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_FileRead&&(identical(other.token, token) || other.token == token)&&(identical(other.read, read) || other.read == read)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,read,error,systemError);

@override
String toString() {
  return 'OutcomeInput.fileRead(token: $token, read: $read, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_FileReadCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_FileReadCopyWith(OutcomeInput_FileRead value, $Res Function(OutcomeInput_FileRead) _then) = _$OutcomeInput_FileReadCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileReadView? read, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_FileReadCopyWithImpl<$Res>
    implements $OutcomeInput_FileReadCopyWith<$Res> {
  _$OutcomeInput_FileReadCopyWithImpl(this._self, this._then);

  final OutcomeInput_FileRead _self;
  final $Res Function(OutcomeInput_FileRead) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? read = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_FileRead(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,read: freezed == read ? _self.read : read // ignore: cast_nullable_to_non_nullable
as FileReadView?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_FileReplaced extends OutcomeInput {
  const OutcomeInput_FileReplaced({required this.token, this.identity, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  FileIdentityView? identity;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_FileReplacedCopyWith<OutcomeInput_FileReplaced> get copyWith => _$OutcomeInput_FileReplacedCopyWithImpl<OutcomeInput_FileReplaced>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_FileReplaced&&(identical(other.token, token) || other.token == token)&&(identical(other.identity, identity) || other.identity == identity)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,identity,error,systemError);

@override
String toString() {
  return 'OutcomeInput.fileReplaced(token: $token, identity: $identity, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_FileReplacedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_FileReplacedCopyWith(OutcomeInput_FileReplaced value, $Res Function(OutcomeInput_FileReplaced) _then) = _$OutcomeInput_FileReplacedCopyWithImpl;
@useResult
$Res call({
 BigInt token, FileIdentityView? identity, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_FileReplacedCopyWithImpl<$Res>
    implements $OutcomeInput_FileReplacedCopyWith<$Res> {
  _$OutcomeInput_FileReplacedCopyWithImpl(this._self, this._then);

  final OutcomeInput_FileReplaced _self;
  final $Res Function(OutcomeInput_FileReplaced) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? identity = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_FileReplaced(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,identity: freezed == identity ? _self.identity : identity // ignore: cast_nullable_to_non_nullable
as FileIdentityView?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_NewFileWritten extends OutcomeInput {
  const OutcomeInput_NewFileWritten({required this.token, this.created, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  CreatedFileView? created;
 final  FileErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_NewFileWrittenCopyWith<OutcomeInput_NewFileWritten> get copyWith => _$OutcomeInput_NewFileWrittenCopyWithImpl<OutcomeInput_NewFileWritten>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_NewFileWritten&&(identical(other.token, token) || other.token == token)&&(identical(other.created, created) || other.created == created)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,created,error,systemError);

@override
String toString() {
  return 'OutcomeInput.newFileWritten(token: $token, created: $created, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_NewFileWrittenCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_NewFileWrittenCopyWith(OutcomeInput_NewFileWritten value, $Res Function(OutcomeInput_NewFileWritten) _then) = _$OutcomeInput_NewFileWrittenCopyWithImpl;
@useResult
$Res call({
 BigInt token, CreatedFileView? created, FileErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_NewFileWrittenCopyWithImpl<$Res>
    implements $OutcomeInput_NewFileWrittenCopyWith<$Res> {
  _$OutcomeInput_NewFileWrittenCopyWithImpl(this._self, this._then);

  final OutcomeInput_NewFileWritten _self;
  final $Res Function(OutcomeInput_NewFileWritten) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? created = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_NewFileWritten(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,created: freezed == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as CreatedFileView?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_KeychainStored extends OutcomeInput {
  const OutcomeInput_KeychainStored({required this.token, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  KeychainErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_KeychainStoredCopyWith<OutcomeInput_KeychainStored> get copyWith => _$OutcomeInput_KeychainStoredCopyWithImpl<OutcomeInput_KeychainStored>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_KeychainStored&&(identical(other.token, token) || other.token == token)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,error,systemError);

@override
String toString() {
  return 'OutcomeInput.keychainStored(token: $token, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_KeychainStoredCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_KeychainStoredCopyWith(OutcomeInput_KeychainStored value, $Res Function(OutcomeInput_KeychainStored) _then) = _$OutcomeInput_KeychainStoredCopyWithImpl;
@useResult
$Res call({
 BigInt token, KeychainErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_KeychainStoredCopyWithImpl<$Res>
    implements $OutcomeInput_KeychainStoredCopyWith<$Res> {
  _$OutcomeInput_KeychainStoredCopyWithImpl(this._self, this._then);

  final OutcomeInput_KeychainStored _self;
  final $Res Function(OutcomeInput_KeychainStored) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_KeychainStored(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as KeychainErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_KeychainRead extends OutcomeInput {
  const OutcomeInput_KeychainRead({required this.token, this.bytes, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  Uint8List? bytes;
 final  KeychainErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_KeychainReadCopyWith<OutcomeInput_KeychainRead> get copyWith => _$OutcomeInput_KeychainReadCopyWithImpl<OutcomeInput_KeychainRead>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_KeychainRead&&(identical(other.token, token) || other.token == token)&&const DeepCollectionEquality().equals(other.bytes, bytes)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,const DeepCollectionEquality().hash(bytes),error,systemError);

@override
String toString() {
  return 'OutcomeInput.keychainRead(token: $token, bytes: $bytes, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_KeychainReadCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_KeychainReadCopyWith(OutcomeInput_KeychainRead value, $Res Function(OutcomeInput_KeychainRead) _then) = _$OutcomeInput_KeychainReadCopyWithImpl;
@useResult
$Res call({
 BigInt token, Uint8List? bytes, KeychainErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_KeychainReadCopyWithImpl<$Res>
    implements $OutcomeInput_KeychainReadCopyWith<$Res> {
  _$OutcomeInput_KeychainReadCopyWithImpl(this._self, this._then);

  final OutcomeInput_KeychainRead _self;
  final $Res Function(OutcomeInput_KeychainRead) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? bytes = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_KeychainRead(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,bytes: freezed == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as KeychainErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_KeychainDeleted extends OutcomeInput {
  const OutcomeInput_KeychainDeleted({required this.token, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  KeychainErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_KeychainDeletedCopyWith<OutcomeInput_KeychainDeleted> get copyWith => _$OutcomeInput_KeychainDeletedCopyWithImpl<OutcomeInput_KeychainDeleted>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_KeychainDeleted&&(identical(other.token, token) || other.token == token)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,error,systemError);

@override
String toString() {
  return 'OutcomeInput.keychainDeleted(token: $token, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_KeychainDeletedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_KeychainDeletedCopyWith(OutcomeInput_KeychainDeleted value, $Res Function(OutcomeInput_KeychainDeleted) _then) = _$OutcomeInput_KeychainDeletedCopyWithImpl;
@useResult
$Res call({
 BigInt token, KeychainErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_KeychainDeletedCopyWithImpl<$Res>
    implements $OutcomeInput_KeychainDeletedCopyWith<$Res> {
  _$OutcomeInput_KeychainDeletedCopyWithImpl(this._self, this._then);

  final OutcomeInput_KeychainDeleted _self;
  final $Res Function(OutcomeInput_KeychainDeleted) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_KeychainDeleted(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as KeychainErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_KeychainListed extends OutcomeInput {
  const OutcomeInput_KeychainListed({required this.token,  List<String>? accounts, this.error, this.systemError}): _accounts = accounts,super._();
  

 final  BigInt token;
 final  List<String>? _accounts;
 List<String>? get accounts {
  final value = _accounts;
  if (value == null) return null;
  if (_accounts is EqualUnmodifiableListView) return _accounts;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(value);
}

 final  KeychainErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_KeychainListedCopyWith<OutcomeInput_KeychainListed> get copyWith => _$OutcomeInput_KeychainListedCopyWithImpl<OutcomeInput_KeychainListed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_KeychainListed&&(identical(other.token, token) || other.token == token)&&const DeepCollectionEquality().equals(other._accounts, _accounts)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,const DeepCollectionEquality().hash(_accounts),error,systemError);

@override
String toString() {
  return 'OutcomeInput.keychainListed(token: $token, accounts: $accounts, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_KeychainListedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_KeychainListedCopyWith(OutcomeInput_KeychainListed value, $Res Function(OutcomeInput_KeychainListed) _then) = _$OutcomeInput_KeychainListedCopyWithImpl;
@useResult
$Res call({
 BigInt token, List<String>? accounts, KeychainErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_KeychainListedCopyWithImpl<$Res>
    implements $OutcomeInput_KeychainListedCopyWith<$Res> {
  _$OutcomeInput_KeychainListedCopyWithImpl(this._self, this._then);

  final OutcomeInput_KeychainListed _self;
  final $Res Function(OutcomeInput_KeychainListed) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? accounts = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_KeychainListed(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,accounts: freezed == accounts ? _self._accounts : accounts // ignore: cast_nullable_to_non_nullable
as List<String>?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as KeychainErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_BiometricCapability extends OutcomeInput {
  const OutcomeInput_BiometricCapability({required this.token, this.method}): super._();
  

 final  BigInt token;
 final  BiometricMethod? method;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_BiometricCapabilityCopyWith<OutcomeInput_BiometricCapability> get copyWith => _$OutcomeInput_BiometricCapabilityCopyWithImpl<OutcomeInput_BiometricCapability>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_BiometricCapability&&(identical(other.token, token) || other.token == token)&&(identical(other.method, method) || other.method == method));
}


@override
int get hashCode => Object.hash(runtimeType,token,method);

@override
String toString() {
  return 'OutcomeInput.biometricCapability(token: $token, method: $method)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_BiometricCapabilityCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_BiometricCapabilityCopyWith(OutcomeInput_BiometricCapability value, $Res Function(OutcomeInput_BiometricCapability) _then) = _$OutcomeInput_BiometricCapabilityCopyWithImpl;
@useResult
$Res call({
 BigInt token, BiometricMethod? method
});




}
/// @nodoc
class _$OutcomeInput_BiometricCapabilityCopyWithImpl<$Res>
    implements $OutcomeInput_BiometricCapabilityCopyWith<$Res> {
  _$OutcomeInput_BiometricCapabilityCopyWithImpl(this._self, this._then);

  final OutcomeInput_BiometricCapability _self;
  final $Res Function(OutcomeInput_BiometricCapability) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? method = freezed,}) {
  return _then(OutcomeInput_BiometricCapability(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,method: freezed == method ? _self.method : method // ignore: cast_nullable_to_non_nullable
as BiometricMethod?,
  ));
}


}

/// @nodoc


class OutcomeInput_ClipboardImageRead extends OutcomeInput {
  const OutcomeInput_ClipboardImageRead({required this.token, this.bytes, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  Uint8List? bytes;
 final  ImageReadErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_ClipboardImageReadCopyWith<OutcomeInput_ClipboardImageRead> get copyWith => _$OutcomeInput_ClipboardImageReadCopyWithImpl<OutcomeInput_ClipboardImageRead>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_ClipboardImageRead&&(identical(other.token, token) || other.token == token)&&const DeepCollectionEquality().equals(other.bytes, bytes)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,const DeepCollectionEquality().hash(bytes),error,systemError);

@override
String toString() {
  return 'OutcomeInput.clipboardImageRead(token: $token, bytes: $bytes, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_ClipboardImageReadCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_ClipboardImageReadCopyWith(OutcomeInput_ClipboardImageRead value, $Res Function(OutcomeInput_ClipboardImageRead) _then) = _$OutcomeInput_ClipboardImageReadCopyWithImpl;
@useResult
$Res call({
 BigInt token, Uint8List? bytes, ImageReadErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_ClipboardImageReadCopyWithImpl<$Res>
    implements $OutcomeInput_ClipboardImageReadCopyWith<$Res> {
  _$OutcomeInput_ClipboardImageReadCopyWithImpl(this._self, this._then);

  final OutcomeInput_ClipboardImageRead _self;
  final $Res Function(OutcomeInput_ClipboardImageRead) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? bytes = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_ClipboardImageRead(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,bytes: freezed == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as ImageReadErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_ScreenImageCaptured extends OutcomeInput {
  const OutcomeInput_ScreenImageCaptured({required this.token, this.bytes, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  Uint8List? bytes;
 final  ImageReadErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_ScreenImageCapturedCopyWith<OutcomeInput_ScreenImageCaptured> get copyWith => _$OutcomeInput_ScreenImageCapturedCopyWithImpl<OutcomeInput_ScreenImageCaptured>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_ScreenImageCaptured&&(identical(other.token, token) || other.token == token)&&const DeepCollectionEquality().equals(other.bytes, bytes)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,const DeepCollectionEquality().hash(bytes),error,systemError);

@override
String toString() {
  return 'OutcomeInput.screenImageCaptured(token: $token, bytes: $bytes, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_ScreenImageCapturedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_ScreenImageCapturedCopyWith(OutcomeInput_ScreenImageCaptured value, $Res Function(OutcomeInput_ScreenImageCaptured) _then) = _$OutcomeInput_ScreenImageCapturedCopyWithImpl;
@useResult
$Res call({
 BigInt token, Uint8List? bytes, ImageReadErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_ScreenImageCapturedCopyWithImpl<$Res>
    implements $OutcomeInput_ScreenImageCapturedCopyWith<$Res> {
  _$OutcomeInput_ScreenImageCapturedCopyWithImpl(this._self, this._then);

  final OutcomeInput_ScreenImageCaptured _self;
  final $Res Function(OutcomeInput_ScreenImageCaptured) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? bytes = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_ScreenImageCaptured(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,bytes: freezed == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as ImageReadErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_PhotoImagePicked extends OutcomeInput {
  const OutcomeInput_PhotoImagePicked({required this.token, this.bytes, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  Uint8List? bytes;
 final  ImageReadErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_PhotoImagePickedCopyWith<OutcomeInput_PhotoImagePicked> get copyWith => _$OutcomeInput_PhotoImagePickedCopyWithImpl<OutcomeInput_PhotoImagePicked>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_PhotoImagePicked&&(identical(other.token, token) || other.token == token)&&const DeepCollectionEquality().equals(other.bytes, bytes)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,const DeepCollectionEquality().hash(bytes),error,systemError);

@override
String toString() {
  return 'OutcomeInput.photoImagePicked(token: $token, bytes: $bytes, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_PhotoImagePickedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_PhotoImagePickedCopyWith(OutcomeInput_PhotoImagePicked value, $Res Function(OutcomeInput_PhotoImagePicked) _then) = _$OutcomeInput_PhotoImagePickedCopyWithImpl;
@useResult
$Res call({
 BigInt token, Uint8List? bytes, ImageReadErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_PhotoImagePickedCopyWithImpl<$Res>
    implements $OutcomeInput_PhotoImagePickedCopyWith<$Res> {
  _$OutcomeInput_PhotoImagePickedCopyWithImpl(this._self, this._then);

  final OutcomeInput_PhotoImagePicked _self;
  final $Res Function(OutcomeInput_PhotoImagePicked) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? bytes = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_PhotoImagePicked(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,bytes: freezed == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as ImageReadErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_CameraImageCaptured extends OutcomeInput {
  const OutcomeInput_CameraImageCaptured({required this.token, this.bytes, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  Uint8List? bytes;
 final  ImageReadErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_CameraImageCapturedCopyWith<OutcomeInput_CameraImageCaptured> get copyWith => _$OutcomeInput_CameraImageCapturedCopyWithImpl<OutcomeInput_CameraImageCaptured>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_CameraImageCaptured&&(identical(other.token, token) || other.token == token)&&const DeepCollectionEquality().equals(other.bytes, bytes)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,const DeepCollectionEquality().hash(bytes),error,systemError);

@override
String toString() {
  return 'OutcomeInput.cameraImageCaptured(token: $token, bytes: $bytes, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_CameraImageCapturedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_CameraImageCapturedCopyWith(OutcomeInput_CameraImageCaptured value, $Res Function(OutcomeInput_CameraImageCaptured) _then) = _$OutcomeInput_CameraImageCapturedCopyWithImpl;
@useResult
$Res call({
 BigInt token, Uint8List? bytes, ImageReadErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_CameraImageCapturedCopyWithImpl<$Res>
    implements $OutcomeInput_CameraImageCapturedCopyWith<$Res> {
  _$OutcomeInput_CameraImageCapturedCopyWithImpl(this._self, this._then);

  final OutcomeInput_CameraImageCaptured _self;
  final $Res Function(OutcomeInput_CameraImageCaptured) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? bytes = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_CameraImageCaptured(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,bytes: freezed == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as ImageReadErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_ClipboardWritten extends OutcomeInput {
  const OutcomeInput_ClipboardWritten({required this.token, this.clipboardToken}): super._();
  

 final  BigInt token;
 final  String? clipboardToken;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_ClipboardWrittenCopyWith<OutcomeInput_ClipboardWritten> get copyWith => _$OutcomeInput_ClipboardWrittenCopyWithImpl<OutcomeInput_ClipboardWritten>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_ClipboardWritten&&(identical(other.token, token) || other.token == token)&&(identical(other.clipboardToken, clipboardToken) || other.clipboardToken == clipboardToken));
}


@override
int get hashCode => Object.hash(runtimeType,token,clipboardToken);

@override
String toString() {
  return 'OutcomeInput.clipboardWritten(token: $token, clipboardToken: $clipboardToken)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_ClipboardWrittenCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_ClipboardWrittenCopyWith(OutcomeInput_ClipboardWritten value, $Res Function(OutcomeInput_ClipboardWritten) _then) = _$OutcomeInput_ClipboardWrittenCopyWithImpl;
@useResult
$Res call({
 BigInt token, String? clipboardToken
});




}
/// @nodoc
class _$OutcomeInput_ClipboardWrittenCopyWithImpl<$Res>
    implements $OutcomeInput_ClipboardWrittenCopyWith<$Res> {
  _$OutcomeInput_ClipboardWrittenCopyWithImpl(this._self, this._then);

  final OutcomeInput_ClipboardWritten _self;
  final $Res Function(OutcomeInput_ClipboardWritten) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? clipboardToken = freezed,}) {
  return _then(OutcomeInput_ClipboardWritten(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,clipboardToken: freezed == clipboardToken ? _self.clipboardToken : clipboardToken // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc


class OutcomeInput_ClipboardCleared extends OutcomeInput {
  const OutcomeInput_ClipboardCleared({required this.token, required this.result, this.systemError}): super._();
  

 final  BigInt token;
 final  ClipboardClearResultView result;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_ClipboardClearedCopyWith<OutcomeInput_ClipboardCleared> get copyWith => _$OutcomeInput_ClipboardClearedCopyWithImpl<OutcomeInput_ClipboardCleared>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_ClipboardCleared&&(identical(other.token, token) || other.token == token)&&(identical(other.result, result) || other.result == result)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,result,systemError);

@override
String toString() {
  return 'OutcomeInput.clipboardCleared(token: $token, result: $result, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_ClipboardClearedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_ClipboardClearedCopyWith(OutcomeInput_ClipboardCleared value, $Res Function(OutcomeInput_ClipboardCleared) _then) = _$OutcomeInput_ClipboardClearedCopyWithImpl;
@useResult
$Res call({
 BigInt token, ClipboardClearResultView result, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_ClipboardClearedCopyWithImpl<$Res>
    implements $OutcomeInput_ClipboardClearedCopyWith<$Res> {
  _$OutcomeInput_ClipboardClearedCopyWithImpl(this._self, this._then);

  final OutcomeInput_ClipboardCleared _self;
  final $Res Function(OutcomeInput_ClipboardCleared) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? result = null,Object? systemError = freezed,}) {
  return _then(OutcomeInput_ClipboardCleared(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,result: null == result ? _self.result : result // ignore: cast_nullable_to_non_nullable
as ClipboardClearResultView,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_UrlOpened extends OutcomeInput {
  const OutcomeInput_UrlOpened({required this.token, required this.opened}): super._();
  

 final  BigInt token;
 final  bool opened;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_UrlOpenedCopyWith<OutcomeInput_UrlOpened> get copyWith => _$OutcomeInput_UrlOpenedCopyWithImpl<OutcomeInput_UrlOpened>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_UrlOpened&&(identical(other.token, token) || other.token == token)&&(identical(other.opened, opened) || other.opened == opened));
}


@override
int get hashCode => Object.hash(runtimeType,token,opened);

@override
String toString() {
  return 'OutcomeInput.urlOpened(token: $token, opened: $opened)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_UrlOpenedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_UrlOpenedCopyWith(OutcomeInput_UrlOpened value, $Res Function(OutcomeInput_UrlOpened) _then) = _$OutcomeInput_UrlOpenedCopyWithImpl;
@useResult
$Res call({
 BigInt token, bool opened
});




}
/// @nodoc
class _$OutcomeInput_UrlOpenedCopyWithImpl<$Res>
    implements $OutcomeInput_UrlOpenedCopyWith<$Res> {
  _$OutcomeInput_UrlOpenedCopyWithImpl(this._self, this._then);

  final OutcomeInput_UrlOpened _self;
  final $Res Function(OutcomeInput_UrlOpened) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? opened = null,}) {
  return _then(OutcomeInput_UrlOpened(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,opened: null == opened ? _self.opened : opened // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class OutcomeInput_WebAuthOpened extends OutcomeInput {
  const OutcomeInput_WebAuthOpened({required this.token, this.callbackUrl, this.error, this.systemError}): super._();
  

 final  BigInt token;
 final  String? callbackUrl;
 final  WebAuthErrorView? error;
 final  SystemErrorView? systemError;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OutcomeInput_WebAuthOpenedCopyWith<OutcomeInput_WebAuthOpened> get copyWith => _$OutcomeInput_WebAuthOpenedCopyWithImpl<OutcomeInput_WebAuthOpened>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_WebAuthOpened&&(identical(other.token, token) || other.token == token)&&(identical(other.callbackUrl, callbackUrl) || other.callbackUrl == callbackUrl)&&(identical(other.error, error) || other.error == error)&&(identical(other.systemError, systemError) || other.systemError == systemError));
}


@override
int get hashCode => Object.hash(runtimeType,token,callbackUrl,error,systemError);

@override
String toString() {
  return 'OutcomeInput.webAuthOpened(token: $token, callbackUrl: $callbackUrl, error: $error, systemError: $systemError)';
}


}

/// @nodoc
abstract mixin class $OutcomeInput_WebAuthOpenedCopyWith<$Res> implements $OutcomeInputCopyWith<$Res> {
  factory $OutcomeInput_WebAuthOpenedCopyWith(OutcomeInput_WebAuthOpened value, $Res Function(OutcomeInput_WebAuthOpened) _then) = _$OutcomeInput_WebAuthOpenedCopyWithImpl;
@useResult
$Res call({
 BigInt token, String? callbackUrl, WebAuthErrorView? error, SystemErrorView? systemError
});




}
/// @nodoc
class _$OutcomeInput_WebAuthOpenedCopyWithImpl<$Res>
    implements $OutcomeInput_WebAuthOpenedCopyWith<$Res> {
  _$OutcomeInput_WebAuthOpenedCopyWithImpl(this._self, this._then);

  final OutcomeInput_WebAuthOpened _self;
  final $Res Function(OutcomeInput_WebAuthOpened) _then;

/// Create a copy of OutcomeInput
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? callbackUrl = freezed,Object? error = freezed,Object? systemError = freezed,}) {
  return _then(OutcomeInput_WebAuthOpened(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,callbackUrl: freezed == callbackUrl ? _self.callbackUrl : callbackUrl // ignore: cast_nullable_to_non_nullable
as String?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as WebAuthErrorView?,systemError: freezed == systemError ? _self.systemError : systemError // ignore: cast_nullable_to_non_nullable
as SystemErrorView?,
  ));
}


}

/// @nodoc


class OutcomeInput_Woke extends OutcomeInput {
  const OutcomeInput_Woke(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OutcomeInput_Woke);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'OutcomeInput.woke()';
}


}




// dart format on
