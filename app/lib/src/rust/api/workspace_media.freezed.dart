// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'workspace_media.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$WorkspaceAttachmentPreviewView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WorkspaceAttachmentPreviewView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'WorkspaceAttachmentPreviewView()';
}


}

/// @nodoc
class $WorkspaceAttachmentPreviewViewCopyWith<$Res>  {
$WorkspaceAttachmentPreviewViewCopyWith(WorkspaceAttachmentPreviewView _, $Res Function(WorkspaceAttachmentPreviewView) __);
}


/// Adds pattern-matching-related methods to [WorkspaceAttachmentPreviewView].
extension WorkspaceAttachmentPreviewViewPatterns on WorkspaceAttachmentPreviewView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( WorkspaceAttachmentPreviewView_Text value)?  text,TResult Function( WorkspaceAttachmentPreviewView_Image value)?  image,required TResult orElse(),}){
final _that = this;
switch (_that) {
case WorkspaceAttachmentPreviewView_Text() when text != null:
return text(_that);case WorkspaceAttachmentPreviewView_Image() when image != null:
return image(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( WorkspaceAttachmentPreviewView_Text value)  text,required TResult Function( WorkspaceAttachmentPreviewView_Image value)  image,}){
final _that = this;
switch (_that) {
case WorkspaceAttachmentPreviewView_Text():
return text(_that);case WorkspaceAttachmentPreviewView_Image():
return image(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( WorkspaceAttachmentPreviewView_Text value)?  text,TResult? Function( WorkspaceAttachmentPreviewView_Image value)?  image,}){
final _that = this;
switch (_that) {
case WorkspaceAttachmentPreviewView_Text() when text != null:
return text(_that);case WorkspaceAttachmentPreviewView_Image() when image != null:
return image(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String content)?  text,TResult Function( Uint8List bytes)?  image,required TResult orElse(),}) {final _that = this;
switch (_that) {
case WorkspaceAttachmentPreviewView_Text() when text != null:
return text(_that.content);case WorkspaceAttachmentPreviewView_Image() when image != null:
return image(_that.bytes);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String content)  text,required TResult Function( Uint8List bytes)  image,}) {final _that = this;
switch (_that) {
case WorkspaceAttachmentPreviewView_Text():
return text(_that.content);case WorkspaceAttachmentPreviewView_Image():
return image(_that.bytes);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String content)?  text,TResult? Function( Uint8List bytes)?  image,}) {final _that = this;
switch (_that) {
case WorkspaceAttachmentPreviewView_Text() when text != null:
return text(_that.content);case WorkspaceAttachmentPreviewView_Image() when image != null:
return image(_that.bytes);case _:
  return null;

}
}

}

/// @nodoc


class WorkspaceAttachmentPreviewView_Text extends WorkspaceAttachmentPreviewView {
  const WorkspaceAttachmentPreviewView_Text({required this.content}): super._();
  

 final  String content;

/// Create a copy of WorkspaceAttachmentPreviewView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WorkspaceAttachmentPreviewView_TextCopyWith<WorkspaceAttachmentPreviewView_Text> get copyWith => _$WorkspaceAttachmentPreviewView_TextCopyWithImpl<WorkspaceAttachmentPreviewView_Text>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WorkspaceAttachmentPreviewView_Text&&(identical(other.content, content) || other.content == content));
}


@override
int get hashCode => Object.hash(runtimeType,content);

@override
String toString() {
  return 'WorkspaceAttachmentPreviewView.text(content: $content)';
}


}

/// @nodoc
abstract mixin class $WorkspaceAttachmentPreviewView_TextCopyWith<$Res> implements $WorkspaceAttachmentPreviewViewCopyWith<$Res> {
  factory $WorkspaceAttachmentPreviewView_TextCopyWith(WorkspaceAttachmentPreviewView_Text value, $Res Function(WorkspaceAttachmentPreviewView_Text) _then) = _$WorkspaceAttachmentPreviewView_TextCopyWithImpl;
@useResult
$Res call({
 String content
});




}
/// @nodoc
class _$WorkspaceAttachmentPreviewView_TextCopyWithImpl<$Res>
    implements $WorkspaceAttachmentPreviewView_TextCopyWith<$Res> {
  _$WorkspaceAttachmentPreviewView_TextCopyWithImpl(this._self, this._then);

  final WorkspaceAttachmentPreviewView_Text _self;
  final $Res Function(WorkspaceAttachmentPreviewView_Text) _then;

/// Create a copy of WorkspaceAttachmentPreviewView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? content = null,}) {
  return _then(WorkspaceAttachmentPreviewView_Text(
content: null == content ? _self.content : content // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class WorkspaceAttachmentPreviewView_Image extends WorkspaceAttachmentPreviewView {
  const WorkspaceAttachmentPreviewView_Image({required this.bytes}): super._();
  

 final  Uint8List bytes;

/// Create a copy of WorkspaceAttachmentPreviewView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WorkspaceAttachmentPreviewView_ImageCopyWith<WorkspaceAttachmentPreviewView_Image> get copyWith => _$WorkspaceAttachmentPreviewView_ImageCopyWithImpl<WorkspaceAttachmentPreviewView_Image>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WorkspaceAttachmentPreviewView_Image&&const DeepCollectionEquality().equals(other.bytes, bytes));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(bytes));

@override
String toString() {
  return 'WorkspaceAttachmentPreviewView.image(bytes: $bytes)';
}


}

/// @nodoc
abstract mixin class $WorkspaceAttachmentPreviewView_ImageCopyWith<$Res> implements $WorkspaceAttachmentPreviewViewCopyWith<$Res> {
  factory $WorkspaceAttachmentPreviewView_ImageCopyWith(WorkspaceAttachmentPreviewView_Image value, $Res Function(WorkspaceAttachmentPreviewView_Image) _then) = _$WorkspaceAttachmentPreviewView_ImageCopyWithImpl;
@useResult
$Res call({
 Uint8List bytes
});




}
/// @nodoc
class _$WorkspaceAttachmentPreviewView_ImageCopyWithImpl<$Res>
    implements $WorkspaceAttachmentPreviewView_ImageCopyWith<$Res> {
  _$WorkspaceAttachmentPreviewView_ImageCopyWithImpl(this._self, this._then);

  final WorkspaceAttachmentPreviewView_Image _self;
  final $Res Function(WorkspaceAttachmentPreviewView_Image) _then;

/// Create a copy of WorkspaceAttachmentPreviewView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? bytes = null,}) {
  return _then(WorkspaceAttachmentPreviewView_Image(
bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

// dart format on
