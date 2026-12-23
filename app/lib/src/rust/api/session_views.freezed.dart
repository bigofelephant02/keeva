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

// dart format on
