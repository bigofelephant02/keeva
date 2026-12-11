// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'workspace_transfer.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ImportPhaseView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ImportPhaseView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ImportPhaseView()';
}


}

/// @nodoc
class $ImportPhaseViewCopyWith<$Res>  {
$ImportPhaseViewCopyWith(ImportPhaseView _, $Res Function(ImportPhaseView) __);
}


/// Adds pattern-matching-related methods to [ImportPhaseView].
extension ImportPhaseViewPatterns on ImportPhaseView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( ImportPhaseView_Idle value)?  idle,TResult Function( ImportPhaseView_Choosing value)?  choosing,TResult Function( ImportPhaseView_Reading value)?  reading,TResult Function( ImportPhaseView_NeedsCredentials value)?  needsCredentials,TResult Function( ImportPhaseView_Ready value)?  ready,TResult Function( ImportPhaseView_Saving value)?  saving,required TResult orElse(),}){
final _that = this;
switch (_that) {
case ImportPhaseView_Idle() when idle != null:
return idle(_that);case ImportPhaseView_Choosing() when choosing != null:
return choosing(_that);case ImportPhaseView_Reading() when reading != null:
return reading(_that);case ImportPhaseView_NeedsCredentials() when needsCredentials != null:
return needsCredentials(_that);case ImportPhaseView_Ready() when ready != null:
return ready(_that);case ImportPhaseView_Saving() when saving != null:
return saving(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( ImportPhaseView_Idle value)  idle,required TResult Function( ImportPhaseView_Choosing value)  choosing,required TResult Function( ImportPhaseView_Reading value)  reading,required TResult Function( ImportPhaseView_NeedsCredentials value)  needsCredentials,required TResult Function( ImportPhaseView_Ready value)  ready,required TResult Function( ImportPhaseView_Saving value)  saving,}){
final _that = this;
switch (_that) {
case ImportPhaseView_Idle():
return idle(_that);case ImportPhaseView_Choosing():
return choosing(_that);case ImportPhaseView_Reading():
return reading(_that);case ImportPhaseView_NeedsCredentials():
return needsCredentials(_that);case ImportPhaseView_Ready():
return ready(_that);case ImportPhaseView_Saving():
return saving(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( ImportPhaseView_Idle value)?  idle,TResult? Function( ImportPhaseView_Choosing value)?  choosing,TResult? Function( ImportPhaseView_Reading value)?  reading,TResult? Function( ImportPhaseView_NeedsCredentials value)?  needsCredentials,TResult? Function( ImportPhaseView_Ready value)?  ready,TResult? Function( ImportPhaseView_Saving value)?  saving,}){
final _that = this;
switch (_that) {
case ImportPhaseView_Idle() when idle != null:
return idle(_that);case ImportPhaseView_Choosing() when choosing != null:
return choosing(_that);case ImportPhaseView_Reading() when reading != null:
return reading(_that);case ImportPhaseView_NeedsCredentials() when needsCredentials != null:
return needsCredentials(_that);case ImportPhaseView_Ready() when ready != null:
return ready(_that);case ImportPhaseView_Saving() when saving != null:
return saving(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  idle,TResult Function()?  choosing,TResult Function()?  reading,TResult Function( String? fileName,  bool hasKeyFile,  String? keyFileName,  TransferFailureView? error)?  needsCredentials,TResult Function( String? fileName,  ImportPreviewView preview,  String targetGroupName)?  ready,TResult Function()?  saving,required TResult orElse(),}) {final _that = this;
switch (_that) {
case ImportPhaseView_Idle() when idle != null:
return idle();case ImportPhaseView_Choosing() when choosing != null:
return choosing();case ImportPhaseView_Reading() when reading != null:
return reading();case ImportPhaseView_NeedsCredentials() when needsCredentials != null:
return needsCredentials(_that.fileName,_that.hasKeyFile,_that.keyFileName,_that.error);case ImportPhaseView_Ready() when ready != null:
return ready(_that.fileName,_that.preview,_that.targetGroupName);case ImportPhaseView_Saving() when saving != null:
return saving();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  idle,required TResult Function()  choosing,required TResult Function()  reading,required TResult Function( String? fileName,  bool hasKeyFile,  String? keyFileName,  TransferFailureView? error)  needsCredentials,required TResult Function( String? fileName,  ImportPreviewView preview,  String targetGroupName)  ready,required TResult Function()  saving,}) {final _that = this;
switch (_that) {
case ImportPhaseView_Idle():
return idle();case ImportPhaseView_Choosing():
return choosing();case ImportPhaseView_Reading():
return reading();case ImportPhaseView_NeedsCredentials():
return needsCredentials(_that.fileName,_that.hasKeyFile,_that.keyFileName,_that.error);case ImportPhaseView_Ready():
return ready(_that.fileName,_that.preview,_that.targetGroupName);case ImportPhaseView_Saving():
return saving();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  idle,TResult? Function()?  choosing,TResult? Function()?  reading,TResult? Function( String? fileName,  bool hasKeyFile,  String? keyFileName,  TransferFailureView? error)?  needsCredentials,TResult? Function( String? fileName,  ImportPreviewView preview,  String targetGroupName)?  ready,TResult? Function()?  saving,}) {final _that = this;
switch (_that) {
case ImportPhaseView_Idle() when idle != null:
return idle();case ImportPhaseView_Choosing() when choosing != null:
return choosing();case ImportPhaseView_Reading() when reading != null:
return reading();case ImportPhaseView_NeedsCredentials() when needsCredentials != null:
return needsCredentials(_that.fileName,_that.hasKeyFile,_that.keyFileName,_that.error);case ImportPhaseView_Ready() when ready != null:
return ready(_that.fileName,_that.preview,_that.targetGroupName);case ImportPhaseView_Saving() when saving != null:
return saving();case _:
  return null;

}
}

}

/// @nodoc


class ImportPhaseView_Idle extends ImportPhaseView {
  const ImportPhaseView_Idle(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ImportPhaseView_Idle);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ImportPhaseView.idle()';
}


}




/// @nodoc


class ImportPhaseView_Choosing extends ImportPhaseView {
  const ImportPhaseView_Choosing(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ImportPhaseView_Choosing);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ImportPhaseView.choosing()';
}


}




/// @nodoc


class ImportPhaseView_Reading extends ImportPhaseView {
  const ImportPhaseView_Reading(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ImportPhaseView_Reading);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ImportPhaseView.reading()';
}


}




/// @nodoc


class ImportPhaseView_NeedsCredentials extends ImportPhaseView {
  const ImportPhaseView_NeedsCredentials({this.fileName, required this.hasKeyFile, this.keyFileName, this.error}): super._();
  

 final  String? fileName;
 final  bool hasKeyFile;
 final  String? keyFileName;
 final  TransferFailureView? error;

/// Create a copy of ImportPhaseView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ImportPhaseView_NeedsCredentialsCopyWith<ImportPhaseView_NeedsCredentials> get copyWith => _$ImportPhaseView_NeedsCredentialsCopyWithImpl<ImportPhaseView_NeedsCredentials>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ImportPhaseView_NeedsCredentials&&(identical(other.fileName, fileName) || other.fileName == fileName)&&(identical(other.hasKeyFile, hasKeyFile) || other.hasKeyFile == hasKeyFile)&&(identical(other.keyFileName, keyFileName) || other.keyFileName == keyFileName)&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,fileName,hasKeyFile,keyFileName,error);

@override
String toString() {
  return 'ImportPhaseView.needsCredentials(fileName: $fileName, hasKeyFile: $hasKeyFile, keyFileName: $keyFileName, error: $error)';
}


}

/// @nodoc
abstract mixin class $ImportPhaseView_NeedsCredentialsCopyWith<$Res> implements $ImportPhaseViewCopyWith<$Res> {
  factory $ImportPhaseView_NeedsCredentialsCopyWith(ImportPhaseView_NeedsCredentials value, $Res Function(ImportPhaseView_NeedsCredentials) _then) = _$ImportPhaseView_NeedsCredentialsCopyWithImpl;
@useResult
$Res call({
 String? fileName, bool hasKeyFile, String? keyFileName, TransferFailureView? error
});


$TransferFailureViewCopyWith<$Res>? get error;

}
/// @nodoc
class _$ImportPhaseView_NeedsCredentialsCopyWithImpl<$Res>
    implements $ImportPhaseView_NeedsCredentialsCopyWith<$Res> {
  _$ImportPhaseView_NeedsCredentialsCopyWithImpl(this._self, this._then);

  final ImportPhaseView_NeedsCredentials _self;
  final $Res Function(ImportPhaseView_NeedsCredentials) _then;

/// Create a copy of ImportPhaseView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? fileName = freezed,Object? hasKeyFile = null,Object? keyFileName = freezed,Object? error = freezed,}) {
  return _then(ImportPhaseView_NeedsCredentials(
fileName: freezed == fileName ? _self.fileName : fileName // ignore: cast_nullable_to_non_nullable
as String?,hasKeyFile: null == hasKeyFile ? _self.hasKeyFile : hasKeyFile // ignore: cast_nullable_to_non_nullable
as bool,keyFileName: freezed == keyFileName ? _self.keyFileName : keyFileName // ignore: cast_nullable_to_non_nullable
as String?,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as TransferFailureView?,
  ));
}

/// Create a copy of ImportPhaseView
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TransferFailureViewCopyWith<$Res>? get error {
    if (_self.error == null) {
    return null;
  }

  return $TransferFailureViewCopyWith<$Res>(_self.error!, (value) {
    return _then(_self.copyWith(error: value));
  });
}
}

/// @nodoc


class ImportPhaseView_Ready extends ImportPhaseView {
  const ImportPhaseView_Ready({this.fileName, required this.preview, required this.targetGroupName}): super._();
  

 final  String? fileName;
 final  ImportPreviewView preview;
 final  String targetGroupName;

/// Create a copy of ImportPhaseView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ImportPhaseView_ReadyCopyWith<ImportPhaseView_Ready> get copyWith => _$ImportPhaseView_ReadyCopyWithImpl<ImportPhaseView_Ready>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ImportPhaseView_Ready&&(identical(other.fileName, fileName) || other.fileName == fileName)&&(identical(other.preview, preview) || other.preview == preview)&&(identical(other.targetGroupName, targetGroupName) || other.targetGroupName == targetGroupName));
}


@override
int get hashCode => Object.hash(runtimeType,fileName,preview,targetGroupName);

@override
String toString() {
  return 'ImportPhaseView.ready(fileName: $fileName, preview: $preview, targetGroupName: $targetGroupName)';
}


}

/// @nodoc
abstract mixin class $ImportPhaseView_ReadyCopyWith<$Res> implements $ImportPhaseViewCopyWith<$Res> {
  factory $ImportPhaseView_ReadyCopyWith(ImportPhaseView_Ready value, $Res Function(ImportPhaseView_Ready) _then) = _$ImportPhaseView_ReadyCopyWithImpl;
@useResult
$Res call({
 String? fileName, ImportPreviewView preview, String targetGroupName
});




}
/// @nodoc
class _$ImportPhaseView_ReadyCopyWithImpl<$Res>
    implements $ImportPhaseView_ReadyCopyWith<$Res> {
  _$ImportPhaseView_ReadyCopyWithImpl(this._self, this._then);

  final ImportPhaseView_Ready _self;
  final $Res Function(ImportPhaseView_Ready) _then;

/// Create a copy of ImportPhaseView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? fileName = freezed,Object? preview = null,Object? targetGroupName = null,}) {
  return _then(ImportPhaseView_Ready(
fileName: freezed == fileName ? _self.fileName : fileName // ignore: cast_nullable_to_non_nullable
as String?,preview: null == preview ? _self.preview : preview // ignore: cast_nullable_to_non_nullable
as ImportPreviewView,targetGroupName: null == targetGroupName ? _self.targetGroupName : targetGroupName // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class ImportPhaseView_Saving extends ImportPhaseView {
  const ImportPhaseView_Saving(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ImportPhaseView_Saving);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ImportPhaseView.saving()';
}


}




/// @nodoc
mixin _$TransferFailureView {

 Enum get field0;



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TransferFailureView&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'TransferFailureView(field0: $field0)';
}


}

/// @nodoc
class $TransferFailureViewCopyWith<$Res>  {
$TransferFailureViewCopyWith(TransferFailureView _, $Res Function(TransferFailureView) __);
}


/// Adds pattern-matching-related methods to [TransferFailureView].
extension TransferFailureViewPatterns on TransferFailureView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( TransferFailureView_Transfer value)?  transfer,TResult Function( TransferFailureView_File value)?  file,required TResult orElse(),}){
final _that = this;
switch (_that) {
case TransferFailureView_Transfer() when transfer != null:
return transfer(_that);case TransferFailureView_File() when file != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( TransferFailureView_Transfer value)  transfer,required TResult Function( TransferFailureView_File value)  file,}){
final _that = this;
switch (_that) {
case TransferFailureView_Transfer():
return transfer(_that);case TransferFailureView_File():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( TransferFailureView_Transfer value)?  transfer,TResult? Function( TransferFailureView_File value)?  file,}){
final _that = this;
switch (_that) {
case TransferFailureView_Transfer() when transfer != null:
return transfer(_that);case TransferFailureView_File() when file != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( TransferErrorView field0)?  transfer,TResult Function( FileErrorView field0)?  file,required TResult orElse(),}) {final _that = this;
switch (_that) {
case TransferFailureView_Transfer() when transfer != null:
return transfer(_that.field0);case TransferFailureView_File() when file != null:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( TransferErrorView field0)  transfer,required TResult Function( FileErrorView field0)  file,}) {final _that = this;
switch (_that) {
case TransferFailureView_Transfer():
return transfer(_that.field0);case TransferFailureView_File():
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( TransferErrorView field0)?  transfer,TResult? Function( FileErrorView field0)?  file,}) {final _that = this;
switch (_that) {
case TransferFailureView_Transfer() when transfer != null:
return transfer(_that.field0);case TransferFailureView_File() when file != null:
return file(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class TransferFailureView_Transfer extends TransferFailureView {
  const TransferFailureView_Transfer(this.field0): super._();
  

@override final  TransferErrorView field0;

/// Create a copy of TransferFailureView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TransferFailureView_TransferCopyWith<TransferFailureView_Transfer> get copyWith => _$TransferFailureView_TransferCopyWithImpl<TransferFailureView_Transfer>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TransferFailureView_Transfer&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'TransferFailureView.transfer(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TransferFailureView_TransferCopyWith<$Res> implements $TransferFailureViewCopyWith<$Res> {
  factory $TransferFailureView_TransferCopyWith(TransferFailureView_Transfer value, $Res Function(TransferFailureView_Transfer) _then) = _$TransferFailureView_TransferCopyWithImpl;
@useResult
$Res call({
 TransferErrorView field0
});




}
/// @nodoc
class _$TransferFailureView_TransferCopyWithImpl<$Res>
    implements $TransferFailureView_TransferCopyWith<$Res> {
  _$TransferFailureView_TransferCopyWithImpl(this._self, this._then);

  final TransferFailureView_Transfer _self;
  final $Res Function(TransferFailureView_Transfer) _then;

/// Create a copy of TransferFailureView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TransferFailureView_Transfer(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as TransferErrorView,
  ));
}


}

/// @nodoc


class TransferFailureView_File extends TransferFailureView {
  const TransferFailureView_File(this.field0): super._();
  

@override final  FileErrorView field0;

/// Create a copy of TransferFailureView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TransferFailureView_FileCopyWith<TransferFailureView_File> get copyWith => _$TransferFailureView_FileCopyWithImpl<TransferFailureView_File>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TransferFailureView_File&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'TransferFailureView.file(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TransferFailureView_FileCopyWith<$Res> implements $TransferFailureViewCopyWith<$Res> {
  factory $TransferFailureView_FileCopyWith(TransferFailureView_File value, $Res Function(TransferFailureView_File) _then) = _$TransferFailureView_FileCopyWithImpl;
@useResult
$Res call({
 FileErrorView field0
});




}
/// @nodoc
class _$TransferFailureView_FileCopyWithImpl<$Res>
    implements $TransferFailureView_FileCopyWith<$Res> {
  _$TransferFailureView_FileCopyWithImpl(this._self, this._then);

  final TransferFailureView_File _self;
  final $Res Function(TransferFailureView_File) _then;

/// Create a copy of TransferFailureView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TransferFailureView_File(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as FileErrorView,
  ));
}


}

// dart format on
