// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'diagnostics.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$DiagnosticExportErrorView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportErrorView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportErrorView()';
}


}

/// @nodoc
class $DiagnosticExportErrorViewCopyWith<$Res>  {
$DiagnosticExportErrorViewCopyWith(DiagnosticExportErrorView _, $Res Function(DiagnosticExportErrorView) __);
}


/// Adds pattern-matching-related methods to [DiagnosticExportErrorView].
extension DiagnosticExportErrorViewPatterns on DiagnosticExportErrorView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( DiagnosticExportErrorView_NoLogs value)?  noLogs,TResult Function( DiagnosticExportErrorView_Busy value)?  busy,TResult Function( DiagnosticExportErrorView_Unavailable value)?  unavailable,TResult Function( DiagnosticExportErrorView_File value)?  file,required TResult orElse(),}){
final _that = this;
switch (_that) {
case DiagnosticExportErrorView_NoLogs() when noLogs != null:
return noLogs(_that);case DiagnosticExportErrorView_Busy() when busy != null:
return busy(_that);case DiagnosticExportErrorView_Unavailable() when unavailable != null:
return unavailable(_that);case DiagnosticExportErrorView_File() when file != null:
return file(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( DiagnosticExportErrorView_NoLogs value)  noLogs,required TResult Function( DiagnosticExportErrorView_Busy value)  busy,required TResult Function( DiagnosticExportErrorView_Unavailable value)  unavailable,required TResult Function( DiagnosticExportErrorView_File value)  file,}){
final _that = this;
switch (_that) {
case DiagnosticExportErrorView_NoLogs():
return noLogs(_that);case DiagnosticExportErrorView_Busy():
return busy(_that);case DiagnosticExportErrorView_Unavailable():
return unavailable(_that);case DiagnosticExportErrorView_File():
return file(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( DiagnosticExportErrorView_NoLogs value)?  noLogs,TResult? Function( DiagnosticExportErrorView_Busy value)?  busy,TResult? Function( DiagnosticExportErrorView_Unavailable value)?  unavailable,TResult? Function( DiagnosticExportErrorView_File value)?  file,}){
final _that = this;
switch (_that) {
case DiagnosticExportErrorView_NoLogs() when noLogs != null:
return noLogs(_that);case DiagnosticExportErrorView_Busy() when busy != null:
return busy(_that);case DiagnosticExportErrorView_Unavailable() when unavailable != null:
return unavailable(_that);case DiagnosticExportErrorView_File() when file != null:
return file(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  noLogs,TResult Function()?  busy,TResult Function()?  unavailable,TResult Function( FileErrorView field0)?  file,required TResult orElse(),}) {final _that = this;
switch (_that) {
case DiagnosticExportErrorView_NoLogs() when noLogs != null:
return noLogs();case DiagnosticExportErrorView_Busy() when busy != null:
return busy();case DiagnosticExportErrorView_Unavailable() when unavailable != null:
return unavailable();case DiagnosticExportErrorView_File() when file != null:
return file(_that.field0);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  noLogs,required TResult Function()  busy,required TResult Function()  unavailable,required TResult Function( FileErrorView field0)  file,}) {final _that = this;
switch (_that) {
case DiagnosticExportErrorView_NoLogs():
return noLogs();case DiagnosticExportErrorView_Busy():
return busy();case DiagnosticExportErrorView_Unavailable():
return unavailable();case DiagnosticExportErrorView_File():
return file(_that.field0);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  noLogs,TResult? Function()?  busy,TResult? Function()?  unavailable,TResult? Function( FileErrorView field0)?  file,}) {final _that = this;
switch (_that) {
case DiagnosticExportErrorView_NoLogs() when noLogs != null:
return noLogs();case DiagnosticExportErrorView_Busy() when busy != null:
return busy();case DiagnosticExportErrorView_Unavailable() when unavailable != null:
return unavailable();case DiagnosticExportErrorView_File() when file != null:
return file(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class DiagnosticExportErrorView_NoLogs extends DiagnosticExportErrorView {
  const DiagnosticExportErrorView_NoLogs(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportErrorView_NoLogs);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportErrorView.noLogs()';
}


}




/// @nodoc


class DiagnosticExportErrorView_Busy extends DiagnosticExportErrorView {
  const DiagnosticExportErrorView_Busy(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportErrorView_Busy);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportErrorView.busy()';
}


}




/// @nodoc


class DiagnosticExportErrorView_Unavailable extends DiagnosticExportErrorView {
  const DiagnosticExportErrorView_Unavailable(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportErrorView_Unavailable);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportErrorView.unavailable()';
}


}




/// @nodoc


class DiagnosticExportErrorView_File extends DiagnosticExportErrorView {
  const DiagnosticExportErrorView_File(this.field0): super._();
  

 final  FileErrorView field0;

/// Create a copy of DiagnosticExportErrorView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DiagnosticExportErrorView_FileCopyWith<DiagnosticExportErrorView_File> get copyWith => _$DiagnosticExportErrorView_FileCopyWithImpl<DiagnosticExportErrorView_File>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportErrorView_File&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DiagnosticExportErrorView.file(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DiagnosticExportErrorView_FileCopyWith<$Res> implements $DiagnosticExportErrorViewCopyWith<$Res> {
  factory $DiagnosticExportErrorView_FileCopyWith(DiagnosticExportErrorView_File value, $Res Function(DiagnosticExportErrorView_File) _then) = _$DiagnosticExportErrorView_FileCopyWithImpl;
@useResult
$Res call({
 FileErrorView field0
});




}
/// @nodoc
class _$DiagnosticExportErrorView_FileCopyWithImpl<$Res>
    implements $DiagnosticExportErrorView_FileCopyWith<$Res> {
  _$DiagnosticExportErrorView_FileCopyWithImpl(this._self, this._then);

  final DiagnosticExportErrorView_File _self;
  final $Res Function(DiagnosticExportErrorView_File) _then;

/// Create a copy of DiagnosticExportErrorView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DiagnosticExportErrorView_File(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as FileErrorView,
  ));
}


}

/// @nodoc
mixin _$DiagnosticExportOutcomeView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportOutcomeView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportOutcomeView()';
}


}

/// @nodoc
class $DiagnosticExportOutcomeViewCopyWith<$Res>  {
$DiagnosticExportOutcomeViewCopyWith(DiagnosticExportOutcomeView _, $Res Function(DiagnosticExportOutcomeView) __);
}


/// Adds pattern-matching-related methods to [DiagnosticExportOutcomeView].
extension DiagnosticExportOutcomeViewPatterns on DiagnosticExportOutcomeView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( DiagnosticExportOutcomeView_Succeeded value)?  succeeded,TResult Function( DiagnosticExportOutcomeView_Cancelled value)?  cancelled,TResult Function( DiagnosticExportOutcomeView_OutcomeUncertain value)?  outcomeUncertain,TResult Function( DiagnosticExportOutcomeView_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case DiagnosticExportOutcomeView_Succeeded() when succeeded != null:
return succeeded(_that);case DiagnosticExportOutcomeView_Cancelled() when cancelled != null:
return cancelled(_that);case DiagnosticExportOutcomeView_OutcomeUncertain() when outcomeUncertain != null:
return outcomeUncertain(_that);case DiagnosticExportOutcomeView_Failed() when failed != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( DiagnosticExportOutcomeView_Succeeded value)  succeeded,required TResult Function( DiagnosticExportOutcomeView_Cancelled value)  cancelled,required TResult Function( DiagnosticExportOutcomeView_OutcomeUncertain value)  outcomeUncertain,required TResult Function( DiagnosticExportOutcomeView_Failed value)  failed,}){
final _that = this;
switch (_that) {
case DiagnosticExportOutcomeView_Succeeded():
return succeeded(_that);case DiagnosticExportOutcomeView_Cancelled():
return cancelled(_that);case DiagnosticExportOutcomeView_OutcomeUncertain():
return outcomeUncertain(_that);case DiagnosticExportOutcomeView_Failed():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( DiagnosticExportOutcomeView_Succeeded value)?  succeeded,TResult? Function( DiagnosticExportOutcomeView_Cancelled value)?  cancelled,TResult? Function( DiagnosticExportOutcomeView_OutcomeUncertain value)?  outcomeUncertain,TResult? Function( DiagnosticExportOutcomeView_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case DiagnosticExportOutcomeView_Succeeded() when succeeded != null:
return succeeded(_that);case DiagnosticExportOutcomeView_Cancelled() when cancelled != null:
return cancelled(_that);case DiagnosticExportOutcomeView_OutcomeUncertain() when outcomeUncertain != null:
return outcomeUncertain(_that);case DiagnosticExportOutcomeView_Failed() when failed != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  succeeded,TResult Function()?  cancelled,TResult Function()?  outcomeUncertain,TResult Function( DiagnosticExportErrorView field0)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case DiagnosticExportOutcomeView_Succeeded() when succeeded != null:
return succeeded();case DiagnosticExportOutcomeView_Cancelled() when cancelled != null:
return cancelled();case DiagnosticExportOutcomeView_OutcomeUncertain() when outcomeUncertain != null:
return outcomeUncertain();case DiagnosticExportOutcomeView_Failed() when failed != null:
return failed(_that.field0);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  succeeded,required TResult Function()  cancelled,required TResult Function()  outcomeUncertain,required TResult Function( DiagnosticExportErrorView field0)  failed,}) {final _that = this;
switch (_that) {
case DiagnosticExportOutcomeView_Succeeded():
return succeeded();case DiagnosticExportOutcomeView_Cancelled():
return cancelled();case DiagnosticExportOutcomeView_OutcomeUncertain():
return outcomeUncertain();case DiagnosticExportOutcomeView_Failed():
return failed(_that.field0);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  succeeded,TResult? Function()?  cancelled,TResult? Function()?  outcomeUncertain,TResult? Function( DiagnosticExportErrorView field0)?  failed,}) {final _that = this;
switch (_that) {
case DiagnosticExportOutcomeView_Succeeded() when succeeded != null:
return succeeded();case DiagnosticExportOutcomeView_Cancelled() when cancelled != null:
return cancelled();case DiagnosticExportOutcomeView_OutcomeUncertain() when outcomeUncertain != null:
return outcomeUncertain();case DiagnosticExportOutcomeView_Failed() when failed != null:
return failed(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class DiagnosticExportOutcomeView_Succeeded extends DiagnosticExportOutcomeView {
  const DiagnosticExportOutcomeView_Succeeded(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportOutcomeView_Succeeded);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportOutcomeView.succeeded()';
}


}




/// @nodoc


class DiagnosticExportOutcomeView_Cancelled extends DiagnosticExportOutcomeView {
  const DiagnosticExportOutcomeView_Cancelled(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportOutcomeView_Cancelled);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportOutcomeView.cancelled()';
}


}




/// @nodoc


class DiagnosticExportOutcomeView_OutcomeUncertain extends DiagnosticExportOutcomeView {
  const DiagnosticExportOutcomeView_OutcomeUncertain(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportOutcomeView_OutcomeUncertain);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DiagnosticExportOutcomeView.outcomeUncertain()';
}


}




/// @nodoc


class DiagnosticExportOutcomeView_Failed extends DiagnosticExportOutcomeView {
  const DiagnosticExportOutcomeView_Failed(this.field0): super._();
  

 final  DiagnosticExportErrorView field0;

/// Create a copy of DiagnosticExportOutcomeView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DiagnosticExportOutcomeView_FailedCopyWith<DiagnosticExportOutcomeView_Failed> get copyWith => _$DiagnosticExportOutcomeView_FailedCopyWithImpl<DiagnosticExportOutcomeView_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiagnosticExportOutcomeView_Failed&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DiagnosticExportOutcomeView.failed(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DiagnosticExportOutcomeView_FailedCopyWith<$Res> implements $DiagnosticExportOutcomeViewCopyWith<$Res> {
  factory $DiagnosticExportOutcomeView_FailedCopyWith(DiagnosticExportOutcomeView_Failed value, $Res Function(DiagnosticExportOutcomeView_Failed) _then) = _$DiagnosticExportOutcomeView_FailedCopyWithImpl;
@useResult
$Res call({
 DiagnosticExportErrorView field0
});


$DiagnosticExportErrorViewCopyWith<$Res> get field0;

}
/// @nodoc
class _$DiagnosticExportOutcomeView_FailedCopyWithImpl<$Res>
    implements $DiagnosticExportOutcomeView_FailedCopyWith<$Res> {
  _$DiagnosticExportOutcomeView_FailedCopyWithImpl(this._self, this._then);

  final DiagnosticExportOutcomeView_Failed _self;
  final $Res Function(DiagnosticExportOutcomeView_Failed) _then;

/// Create a copy of DiagnosticExportOutcomeView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DiagnosticExportOutcomeView_Failed(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as DiagnosticExportErrorView,
  ));
}

/// Create a copy of DiagnosticExportOutcomeView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DiagnosticExportErrorViewCopyWith<$Res> get field0 {
  
  return $DiagnosticExportErrorViewCopyWith<$Res>(_self.field0, (value) {
    return _then(_self.copyWith(field0: value));
  });
}
}

// dart format on
