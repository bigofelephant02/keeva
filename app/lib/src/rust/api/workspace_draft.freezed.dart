// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'workspace_draft.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$DraftAttachmentStatusView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DraftAttachmentStatusView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'DraftAttachmentStatusView()';
}


}

/// @nodoc
class $DraftAttachmentStatusViewCopyWith<$Res>  {
$DraftAttachmentStatusViewCopyWith(DraftAttachmentStatusView _, $Res Function(DraftAttachmentStatusView) __);
}


/// Adds pattern-matching-related methods to [DraftAttachmentStatusView].
extension DraftAttachmentStatusViewPatterns on DraftAttachmentStatusView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( DraftAttachmentStatusView_Accepted value)?  accepted,TResult Function( DraftAttachmentStatusView_ConfirmReplacement value)?  confirmReplacement,TResult Function( DraftAttachmentStatusView_Rejected value)?  rejected,TResult Function( DraftAttachmentStatusView_ReadFailed value)?  readFailed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case DraftAttachmentStatusView_Accepted() when accepted != null:
return accepted(_that);case DraftAttachmentStatusView_ConfirmReplacement() when confirmReplacement != null:
return confirmReplacement(_that);case DraftAttachmentStatusView_Rejected() when rejected != null:
return rejected(_that);case DraftAttachmentStatusView_ReadFailed() when readFailed != null:
return readFailed(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( DraftAttachmentStatusView_Accepted value)  accepted,required TResult Function( DraftAttachmentStatusView_ConfirmReplacement value)  confirmReplacement,required TResult Function( DraftAttachmentStatusView_Rejected value)  rejected,required TResult Function( DraftAttachmentStatusView_ReadFailed value)  readFailed,}){
final _that = this;
switch (_that) {
case DraftAttachmentStatusView_Accepted():
return accepted(_that);case DraftAttachmentStatusView_ConfirmReplacement():
return confirmReplacement(_that);case DraftAttachmentStatusView_Rejected():
return rejected(_that);case DraftAttachmentStatusView_ReadFailed():
return readFailed(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( DraftAttachmentStatusView_Accepted value)?  accepted,TResult? Function( DraftAttachmentStatusView_ConfirmReplacement value)?  confirmReplacement,TResult? Function( DraftAttachmentStatusView_Rejected value)?  rejected,TResult? Function( DraftAttachmentStatusView_ReadFailed value)?  readFailed,}){
final _that = this;
switch (_that) {
case DraftAttachmentStatusView_Accepted() when accepted != null:
return accepted(_that);case DraftAttachmentStatusView_ConfirmReplacement() when confirmReplacement != null:
return confirmReplacement(_that);case DraftAttachmentStatusView_Rejected() when rejected != null:
return rejected(_that);case DraftAttachmentStatusView_ReadFailed() when readFailed != null:
return readFailed(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( DraftView draft)?  accepted,TResult Function( BigInt token,  String name)?  confirmReplacement,TResult Function( DraftIssueView issue)?  rejected,TResult Function( FileErrorView error)?  readFailed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case DraftAttachmentStatusView_Accepted() when accepted != null:
return accepted(_that.draft);case DraftAttachmentStatusView_ConfirmReplacement() when confirmReplacement != null:
return confirmReplacement(_that.token,_that.name);case DraftAttachmentStatusView_Rejected() when rejected != null:
return rejected(_that.issue);case DraftAttachmentStatusView_ReadFailed() when readFailed != null:
return readFailed(_that.error);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( DraftView draft)  accepted,required TResult Function( BigInt token,  String name)  confirmReplacement,required TResult Function( DraftIssueView issue)  rejected,required TResult Function( FileErrorView error)  readFailed,}) {final _that = this;
switch (_that) {
case DraftAttachmentStatusView_Accepted():
return accepted(_that.draft);case DraftAttachmentStatusView_ConfirmReplacement():
return confirmReplacement(_that.token,_that.name);case DraftAttachmentStatusView_Rejected():
return rejected(_that.issue);case DraftAttachmentStatusView_ReadFailed():
return readFailed(_that.error);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( DraftView draft)?  accepted,TResult? Function( BigInt token,  String name)?  confirmReplacement,TResult? Function( DraftIssueView issue)?  rejected,TResult? Function( FileErrorView error)?  readFailed,}) {final _that = this;
switch (_that) {
case DraftAttachmentStatusView_Accepted() when accepted != null:
return accepted(_that.draft);case DraftAttachmentStatusView_ConfirmReplacement() when confirmReplacement != null:
return confirmReplacement(_that.token,_that.name);case DraftAttachmentStatusView_Rejected() when rejected != null:
return rejected(_that.issue);case DraftAttachmentStatusView_ReadFailed() when readFailed != null:
return readFailed(_that.error);case _:
  return null;

}
}

}

/// @nodoc


class DraftAttachmentStatusView_Accepted extends DraftAttachmentStatusView {
  const DraftAttachmentStatusView_Accepted({required this.draft}): super._();
  

 final  DraftView draft;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DraftAttachmentStatusView_AcceptedCopyWith<DraftAttachmentStatusView_Accepted> get copyWith => _$DraftAttachmentStatusView_AcceptedCopyWithImpl<DraftAttachmentStatusView_Accepted>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DraftAttachmentStatusView_Accepted&&(identical(other.draft, draft) || other.draft == draft));
}


@override
int get hashCode => Object.hash(runtimeType,draft);

@override
String toString() {
  return 'DraftAttachmentStatusView.accepted(draft: $draft)';
}


}

/// @nodoc
abstract mixin class $DraftAttachmentStatusView_AcceptedCopyWith<$Res> implements $DraftAttachmentStatusViewCopyWith<$Res> {
  factory $DraftAttachmentStatusView_AcceptedCopyWith(DraftAttachmentStatusView_Accepted value, $Res Function(DraftAttachmentStatusView_Accepted) _then) = _$DraftAttachmentStatusView_AcceptedCopyWithImpl;
@useResult
$Res call({
 DraftView draft
});




}
/// @nodoc
class _$DraftAttachmentStatusView_AcceptedCopyWithImpl<$Res>
    implements $DraftAttachmentStatusView_AcceptedCopyWith<$Res> {
  _$DraftAttachmentStatusView_AcceptedCopyWithImpl(this._self, this._then);

  final DraftAttachmentStatusView_Accepted _self;
  final $Res Function(DraftAttachmentStatusView_Accepted) _then;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? draft = null,}) {
  return _then(DraftAttachmentStatusView_Accepted(
draft: null == draft ? _self.draft : draft // ignore: cast_nullable_to_non_nullable
as DraftView,
  ));
}


}

/// @nodoc


class DraftAttachmentStatusView_ConfirmReplacement extends DraftAttachmentStatusView {
  const DraftAttachmentStatusView_ConfirmReplacement({required this.token, required this.name}): super._();
  

 final  BigInt token;
 final  String name;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DraftAttachmentStatusView_ConfirmReplacementCopyWith<DraftAttachmentStatusView_ConfirmReplacement> get copyWith => _$DraftAttachmentStatusView_ConfirmReplacementCopyWithImpl<DraftAttachmentStatusView_ConfirmReplacement>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DraftAttachmentStatusView_ConfirmReplacement&&(identical(other.token, token) || other.token == token)&&(identical(other.name, name) || other.name == name));
}


@override
int get hashCode => Object.hash(runtimeType,token,name);

@override
String toString() {
  return 'DraftAttachmentStatusView.confirmReplacement(token: $token, name: $name)';
}


}

/// @nodoc
abstract mixin class $DraftAttachmentStatusView_ConfirmReplacementCopyWith<$Res> implements $DraftAttachmentStatusViewCopyWith<$Res> {
  factory $DraftAttachmentStatusView_ConfirmReplacementCopyWith(DraftAttachmentStatusView_ConfirmReplacement value, $Res Function(DraftAttachmentStatusView_ConfirmReplacement) _then) = _$DraftAttachmentStatusView_ConfirmReplacementCopyWithImpl;
@useResult
$Res call({
 BigInt token, String name
});




}
/// @nodoc
class _$DraftAttachmentStatusView_ConfirmReplacementCopyWithImpl<$Res>
    implements $DraftAttachmentStatusView_ConfirmReplacementCopyWith<$Res> {
  _$DraftAttachmentStatusView_ConfirmReplacementCopyWithImpl(this._self, this._then);

  final DraftAttachmentStatusView_ConfirmReplacement _self;
  final $Res Function(DraftAttachmentStatusView_ConfirmReplacement) _then;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? token = null,Object? name = null,}) {
  return _then(DraftAttachmentStatusView_ConfirmReplacement(
token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as BigInt,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class DraftAttachmentStatusView_Rejected extends DraftAttachmentStatusView {
  const DraftAttachmentStatusView_Rejected({required this.issue}): super._();
  

 final  DraftIssueView issue;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DraftAttachmentStatusView_RejectedCopyWith<DraftAttachmentStatusView_Rejected> get copyWith => _$DraftAttachmentStatusView_RejectedCopyWithImpl<DraftAttachmentStatusView_Rejected>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DraftAttachmentStatusView_Rejected&&(identical(other.issue, issue) || other.issue == issue));
}


@override
int get hashCode => Object.hash(runtimeType,issue);

@override
String toString() {
  return 'DraftAttachmentStatusView.rejected(issue: $issue)';
}


}

/// @nodoc
abstract mixin class $DraftAttachmentStatusView_RejectedCopyWith<$Res> implements $DraftAttachmentStatusViewCopyWith<$Res> {
  factory $DraftAttachmentStatusView_RejectedCopyWith(DraftAttachmentStatusView_Rejected value, $Res Function(DraftAttachmentStatusView_Rejected) _then) = _$DraftAttachmentStatusView_RejectedCopyWithImpl;
@useResult
$Res call({
 DraftIssueView issue
});




}
/// @nodoc
class _$DraftAttachmentStatusView_RejectedCopyWithImpl<$Res>
    implements $DraftAttachmentStatusView_RejectedCopyWith<$Res> {
  _$DraftAttachmentStatusView_RejectedCopyWithImpl(this._self, this._then);

  final DraftAttachmentStatusView_Rejected _self;
  final $Res Function(DraftAttachmentStatusView_Rejected) _then;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? issue = null,}) {
  return _then(DraftAttachmentStatusView_Rejected(
issue: null == issue ? _self.issue : issue // ignore: cast_nullable_to_non_nullable
as DraftIssueView,
  ));
}


}

/// @nodoc


class DraftAttachmentStatusView_ReadFailed extends DraftAttachmentStatusView {
  const DraftAttachmentStatusView_ReadFailed({required this.error}): super._();
  

 final  FileErrorView error;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DraftAttachmentStatusView_ReadFailedCopyWith<DraftAttachmentStatusView_ReadFailed> get copyWith => _$DraftAttachmentStatusView_ReadFailedCopyWithImpl<DraftAttachmentStatusView_ReadFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DraftAttachmentStatusView_ReadFailed&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'DraftAttachmentStatusView.readFailed(error: $error)';
}


}

/// @nodoc
abstract mixin class $DraftAttachmentStatusView_ReadFailedCopyWith<$Res> implements $DraftAttachmentStatusViewCopyWith<$Res> {
  factory $DraftAttachmentStatusView_ReadFailedCopyWith(DraftAttachmentStatusView_ReadFailed value, $Res Function(DraftAttachmentStatusView_ReadFailed) _then) = _$DraftAttachmentStatusView_ReadFailedCopyWithImpl;
@useResult
$Res call({
 FileErrorView error
});




}
/// @nodoc
class _$DraftAttachmentStatusView_ReadFailedCopyWithImpl<$Res>
    implements $DraftAttachmentStatusView_ReadFailedCopyWith<$Res> {
  _$DraftAttachmentStatusView_ReadFailedCopyWithImpl(this._self, this._then);

  final DraftAttachmentStatusView_ReadFailed _self;
  final $Res Function(DraftAttachmentStatusView_ReadFailed) _then;

/// Create a copy of DraftAttachmentStatusView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(DraftAttachmentStatusView_ReadFailed(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as FileErrorView,
  ));
}


}

/// @nodoc
mixin _$TotpSetupStatusView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TotpSetupStatusView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'TotpSetupStatusView()';
}


}

/// @nodoc
class $TotpSetupStatusViewCopyWith<$Res>  {
$TotpSetupStatusViewCopyWith(TotpSetupStatusView _, $Res Function(TotpSetupStatusView) __);
}


/// Adds pattern-matching-related methods to [TotpSetupStatusView].
extension TotpSetupStatusViewPatterns on TotpSetupStatusView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( TotpSetupStatusView_Preview value)?  preview,TResult Function( TotpSetupStatusView_Cancelled value)?  cancelled,TResult Function( TotpSetupStatusView_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case TotpSetupStatusView_Preview() when preview != null:
return preview(_that);case TotpSetupStatusView_Cancelled() when cancelled != null:
return cancelled(_that);case TotpSetupStatusView_Failed() when failed != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( TotpSetupStatusView_Preview value)  preview,required TResult Function( TotpSetupStatusView_Cancelled value)  cancelled,required TResult Function( TotpSetupStatusView_Failed value)  failed,}){
final _that = this;
switch (_that) {
case TotpSetupStatusView_Preview():
return preview(_that);case TotpSetupStatusView_Cancelled():
return cancelled(_that);case TotpSetupStatusView_Failed():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( TotpSetupStatusView_Preview value)?  preview,TResult? Function( TotpSetupStatusView_Cancelled value)?  cancelled,TResult? Function( TotpSetupStatusView_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case TotpSetupStatusView_Preview() when preview != null:
return preview(_that);case TotpSetupStatusView_Cancelled() when cancelled != null:
return cancelled(_that);case TotpSetupStatusView_Failed() when failed != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( TotpPreviewView preview)?  preview,TResult Function()?  cancelled,TResult Function( TotpSetupSourceView source,  TotpSetupErrorView error)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case TotpSetupStatusView_Preview() when preview != null:
return preview(_that.preview);case TotpSetupStatusView_Cancelled() when cancelled != null:
return cancelled();case TotpSetupStatusView_Failed() when failed != null:
return failed(_that.source,_that.error);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( TotpPreviewView preview)  preview,required TResult Function()  cancelled,required TResult Function( TotpSetupSourceView source,  TotpSetupErrorView error)  failed,}) {final _that = this;
switch (_that) {
case TotpSetupStatusView_Preview():
return preview(_that.preview);case TotpSetupStatusView_Cancelled():
return cancelled();case TotpSetupStatusView_Failed():
return failed(_that.source,_that.error);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( TotpPreviewView preview)?  preview,TResult? Function()?  cancelled,TResult? Function( TotpSetupSourceView source,  TotpSetupErrorView error)?  failed,}) {final _that = this;
switch (_that) {
case TotpSetupStatusView_Preview() when preview != null:
return preview(_that.preview);case TotpSetupStatusView_Cancelled() when cancelled != null:
return cancelled();case TotpSetupStatusView_Failed() when failed != null:
return failed(_that.source,_that.error);case _:
  return null;

}
}

}

/// @nodoc


class TotpSetupStatusView_Preview extends TotpSetupStatusView {
  const TotpSetupStatusView_Preview({required this.preview}): super._();
  

 final  TotpPreviewView preview;

/// Create a copy of TotpSetupStatusView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TotpSetupStatusView_PreviewCopyWith<TotpSetupStatusView_Preview> get copyWith => _$TotpSetupStatusView_PreviewCopyWithImpl<TotpSetupStatusView_Preview>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TotpSetupStatusView_Preview&&(identical(other.preview, preview) || other.preview == preview));
}


@override
int get hashCode => Object.hash(runtimeType,preview);

@override
String toString() {
  return 'TotpSetupStatusView.preview(preview: $preview)';
}


}

/// @nodoc
abstract mixin class $TotpSetupStatusView_PreviewCopyWith<$Res> implements $TotpSetupStatusViewCopyWith<$Res> {
  factory $TotpSetupStatusView_PreviewCopyWith(TotpSetupStatusView_Preview value, $Res Function(TotpSetupStatusView_Preview) _then) = _$TotpSetupStatusView_PreviewCopyWithImpl;
@useResult
$Res call({
 TotpPreviewView preview
});




}
/// @nodoc
class _$TotpSetupStatusView_PreviewCopyWithImpl<$Res>
    implements $TotpSetupStatusView_PreviewCopyWith<$Res> {
  _$TotpSetupStatusView_PreviewCopyWithImpl(this._self, this._then);

  final TotpSetupStatusView_Preview _self;
  final $Res Function(TotpSetupStatusView_Preview) _then;

/// Create a copy of TotpSetupStatusView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? preview = null,}) {
  return _then(TotpSetupStatusView_Preview(
preview: null == preview ? _self.preview : preview // ignore: cast_nullable_to_non_nullable
as TotpPreviewView,
  ));
}


}

/// @nodoc


class TotpSetupStatusView_Cancelled extends TotpSetupStatusView {
  const TotpSetupStatusView_Cancelled(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TotpSetupStatusView_Cancelled);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'TotpSetupStatusView.cancelled()';
}


}




/// @nodoc


class TotpSetupStatusView_Failed extends TotpSetupStatusView {
  const TotpSetupStatusView_Failed({required this.source, required this.error}): super._();
  

 final  TotpSetupSourceView source;
 final  TotpSetupErrorView error;

/// Create a copy of TotpSetupStatusView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TotpSetupStatusView_FailedCopyWith<TotpSetupStatusView_Failed> get copyWith => _$TotpSetupStatusView_FailedCopyWithImpl<TotpSetupStatusView_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TotpSetupStatusView_Failed&&(identical(other.source, source) || other.source == source)&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,source,error);

@override
String toString() {
  return 'TotpSetupStatusView.failed(source: $source, error: $error)';
}


}

/// @nodoc
abstract mixin class $TotpSetupStatusView_FailedCopyWith<$Res> implements $TotpSetupStatusViewCopyWith<$Res> {
  factory $TotpSetupStatusView_FailedCopyWith(TotpSetupStatusView_Failed value, $Res Function(TotpSetupStatusView_Failed) _then) = _$TotpSetupStatusView_FailedCopyWithImpl;
@useResult
$Res call({
 TotpSetupSourceView source, TotpSetupErrorView error
});




}
/// @nodoc
class _$TotpSetupStatusView_FailedCopyWithImpl<$Res>
    implements $TotpSetupStatusView_FailedCopyWith<$Res> {
  _$TotpSetupStatusView_FailedCopyWithImpl(this._self, this._then);

  final TotpSetupStatusView_Failed _self;
  final $Res Function(TotpSetupStatusView_Failed) _then;

/// Create a copy of TotpSetupStatusView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? source = null,Object? error = null,}) {
  return _then(TotpSetupStatusView_Failed(
source: null == source ? _self.source : source // ignore: cast_nullable_to_non_nullable
as TotpSetupSourceView,error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as TotpSetupErrorView,
  ));
}


}

// dart format on
