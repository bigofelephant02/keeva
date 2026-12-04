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
mixin _$AutofillIssueView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutofillIssueView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AutofillIssueView()';
}


}

/// @nodoc
class $AutofillIssueViewCopyWith<$Res>  {
$AutofillIssueViewCopyWith(AutofillIssueView _, $Res Function(AutofillIssueView) __);
}


/// Adds pattern-matching-related methods to [AutofillIssueView].
extension AutofillIssueViewPatterns on AutofillIssueView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( AutofillIssueView_Directory value)?  directory,TResult Function( AutofillIssueView_SecureStore value)?  secureStore,TResult Function( AutofillIssueView_Connection value)?  connection,required TResult orElse(),}){
final _that = this;
switch (_that) {
case AutofillIssueView_Directory() when directory != null:
return directory(_that);case AutofillIssueView_SecureStore() when secureStore != null:
return secureStore(_that);case AutofillIssueView_Connection() when connection != null:
return connection(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( AutofillIssueView_Directory value)  directory,required TResult Function( AutofillIssueView_SecureStore value)  secureStore,required TResult Function( AutofillIssueView_Connection value)  connection,}){
final _that = this;
switch (_that) {
case AutofillIssueView_Directory():
return directory(_that);case AutofillIssueView_SecureStore():
return secureStore(_that);case AutofillIssueView_Connection():
return connection(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( AutofillIssueView_Directory value)?  directory,TResult? Function( AutofillIssueView_SecureStore value)?  secureStore,TResult? Function( AutofillIssueView_Connection value)?  connection,}){
final _that = this;
switch (_that) {
case AutofillIssueView_Directory() when directory != null:
return directory(_that);case AutofillIssueView_SecureStore() when secureStore != null:
return secureStore(_that);case AutofillIssueView_Connection() when connection != null:
return connection(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( FileErrorView error)?  directory,TResult Function()?  secureStore,TResult Function()?  connection,required TResult orElse(),}) {final _that = this;
switch (_that) {
case AutofillIssueView_Directory() when directory != null:
return directory(_that.error);case AutofillIssueView_SecureStore() when secureStore != null:
return secureStore();case AutofillIssueView_Connection() when connection != null:
return connection();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( FileErrorView error)  directory,required TResult Function()  secureStore,required TResult Function()  connection,}) {final _that = this;
switch (_that) {
case AutofillIssueView_Directory():
return directory(_that.error);case AutofillIssueView_SecureStore():
return secureStore();case AutofillIssueView_Connection():
return connection();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( FileErrorView error)?  directory,TResult? Function()?  secureStore,TResult? Function()?  connection,}) {final _that = this;
switch (_that) {
case AutofillIssueView_Directory() when directory != null:
return directory(_that.error);case AutofillIssueView_SecureStore() when secureStore != null:
return secureStore();case AutofillIssueView_Connection() when connection != null:
return connection();case _:
  return null;

}
}

}

/// @nodoc


class AutofillIssueView_Directory extends AutofillIssueView {
  const AutofillIssueView_Directory({required this.error}): super._();


 final  FileErrorView error;

/// Create a copy of AutofillIssueView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AutofillIssueView_DirectoryCopyWith<AutofillIssueView_Directory> get copyWith => _$AutofillIssueView_DirectoryCopyWithImpl<AutofillIssueView_Directory>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutofillIssueView_Directory&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'AutofillIssueView.directory(error: $error)';
}


}

/// @nodoc
abstract mixin class $AutofillIssueView_DirectoryCopyWith<$Res> implements $AutofillIssueViewCopyWith<$Res> {
  factory $AutofillIssueView_DirectoryCopyWith(AutofillIssueView_Directory value, $Res Function(AutofillIssueView_Directory) _then) = _$AutofillIssueView_DirectoryCopyWithImpl;
@useResult
$Res call({
 FileErrorView error
});




}
/// @nodoc
class _$AutofillIssueView_DirectoryCopyWithImpl<$Res>
    implements $AutofillIssueView_DirectoryCopyWith<$Res> {
  _$AutofillIssueView_DirectoryCopyWithImpl(this._self, this._then);

  final AutofillIssueView_Directory _self;
  final $Res Function(AutofillIssueView_Directory) _then;

/// Create a copy of AutofillIssueView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(AutofillIssueView_Directory(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView,
  ));
}


}

/// @nodoc


class AutofillIssueView_SecureStore extends AutofillIssueView {
  const AutofillIssueView_SecureStore(): super._();







@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutofillIssueView_SecureStore);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AutofillIssueView.secureStore()';
}


}




/// @nodoc


class AutofillIssueView_Connection extends AutofillIssueView {
  const AutofillIssueView_Connection(): super._();







@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutofillIssueView_Connection);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AutofillIssueView.connection()';
}


}




// dart format on
