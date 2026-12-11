// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'remote.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$RemoteSubmitErrorView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitErrorView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitErrorView()';
}


}

/// @nodoc
class $RemoteSubmitErrorViewCopyWith<$Res>  {
$RemoteSubmitErrorViewCopyWith(RemoteSubmitErrorView _, $Res Function(RemoteSubmitErrorView) __);
}


/// Adds pattern-matching-related methods to [RemoteSubmitErrorView].
extension RemoteSubmitErrorViewPatterns on RemoteSubmitErrorView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( RemoteSubmitErrorView_Remote value)?  remote,TResult Function( RemoteSubmitErrorView_AccessIssue value)?  accessIssue,TResult Function( RemoteSubmitErrorView_DropboxDisabled value)?  dropboxDisabled,required TResult orElse(),}){
final _that = this;
switch (_that) {
case RemoteSubmitErrorView_Remote() when remote != null:
return remote(_that);case RemoteSubmitErrorView_AccessIssue() when accessIssue != null:
return accessIssue(_that);case RemoteSubmitErrorView_DropboxDisabled() when dropboxDisabled != null:
return dropboxDisabled(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( RemoteSubmitErrorView_Remote value)  remote,required TResult Function( RemoteSubmitErrorView_AccessIssue value)  accessIssue,required TResult Function( RemoteSubmitErrorView_DropboxDisabled value)  dropboxDisabled,}){
final _that = this;
switch (_that) {
case RemoteSubmitErrorView_Remote():
return remote(_that);case RemoteSubmitErrorView_AccessIssue():
return accessIssue(_that);case RemoteSubmitErrorView_DropboxDisabled():
return dropboxDisabled(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( RemoteSubmitErrorView_Remote value)?  remote,TResult? Function( RemoteSubmitErrorView_AccessIssue value)?  accessIssue,TResult? Function( RemoteSubmitErrorView_DropboxDisabled value)?  dropboxDisabled,}){
final _that = this;
switch (_that) {
case RemoteSubmitErrorView_Remote() when remote != null:
return remote(_that);case RemoteSubmitErrorView_AccessIssue() when accessIssue != null:
return accessIssue(_that);case RemoteSubmitErrorView_DropboxDisabled() when dropboxDisabled != null:
return dropboxDisabled(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( RemoteErrorView error)?  remote,TResult Function( AccessIssue issue,  UnavailableReasonView? unavailableReason)?  accessIssue,TResult Function()?  dropboxDisabled,required TResult orElse(),}) {final _that = this;
switch (_that) {
case RemoteSubmitErrorView_Remote() when remote != null:
return remote(_that.error);case RemoteSubmitErrorView_AccessIssue() when accessIssue != null:
return accessIssue(_that.issue,_that.unavailableReason);case RemoteSubmitErrorView_DropboxDisabled() when dropboxDisabled != null:
return dropboxDisabled();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( RemoteErrorView error)  remote,required TResult Function( AccessIssue issue,  UnavailableReasonView? unavailableReason)  accessIssue,required TResult Function()  dropboxDisabled,}) {final _that = this;
switch (_that) {
case RemoteSubmitErrorView_Remote():
return remote(_that.error);case RemoteSubmitErrorView_AccessIssue():
return accessIssue(_that.issue,_that.unavailableReason);case RemoteSubmitErrorView_DropboxDisabled():
return dropboxDisabled();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( RemoteErrorView error)?  remote,TResult? Function( AccessIssue issue,  UnavailableReasonView? unavailableReason)?  accessIssue,TResult? Function()?  dropboxDisabled,}) {final _that = this;
switch (_that) {
case RemoteSubmitErrorView_Remote() when remote != null:
return remote(_that.error);case RemoteSubmitErrorView_AccessIssue() when accessIssue != null:
return accessIssue(_that.issue,_that.unavailableReason);case RemoteSubmitErrorView_DropboxDisabled() when dropboxDisabled != null:
return dropboxDisabled();case _:
  return null;

}
}

}

/// @nodoc


class RemoteSubmitErrorView_Remote extends RemoteSubmitErrorView {
  const RemoteSubmitErrorView_Remote({required this.error}): super._();
  

 final  RemoteErrorView error;

/// Create a copy of RemoteSubmitErrorView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RemoteSubmitErrorView_RemoteCopyWith<RemoteSubmitErrorView_Remote> get copyWith => _$RemoteSubmitErrorView_RemoteCopyWithImpl<RemoteSubmitErrorView_Remote>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitErrorView_Remote&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'RemoteSubmitErrorView.remote(error: $error)';
}


}

/// @nodoc
abstract mixin class $RemoteSubmitErrorView_RemoteCopyWith<$Res> implements $RemoteSubmitErrorViewCopyWith<$Res> {
  factory $RemoteSubmitErrorView_RemoteCopyWith(RemoteSubmitErrorView_Remote value, $Res Function(RemoteSubmitErrorView_Remote) _then) = _$RemoteSubmitErrorView_RemoteCopyWithImpl;
@useResult
$Res call({
 RemoteErrorView error
});




}
/// @nodoc
class _$RemoteSubmitErrorView_RemoteCopyWithImpl<$Res>
    implements $RemoteSubmitErrorView_RemoteCopyWith<$Res> {
  _$RemoteSubmitErrorView_RemoteCopyWithImpl(this._self, this._then);

  final RemoteSubmitErrorView_Remote _self;
  final $Res Function(RemoteSubmitErrorView_Remote) _then;

/// Create a copy of RemoteSubmitErrorView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = null,}) {
  return _then(RemoteSubmitErrorView_Remote(
error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as RemoteErrorView,
  ));
}


}

/// @nodoc


class RemoteSubmitErrorView_AccessIssue extends RemoteSubmitErrorView {
  const RemoteSubmitErrorView_AccessIssue({required this.issue, this.unavailableReason}): super._();
  

 final  AccessIssue issue;
 final  UnavailableReasonView? unavailableReason;

/// Create a copy of RemoteSubmitErrorView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RemoteSubmitErrorView_AccessIssueCopyWith<RemoteSubmitErrorView_AccessIssue> get copyWith => _$RemoteSubmitErrorView_AccessIssueCopyWithImpl<RemoteSubmitErrorView_AccessIssue>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitErrorView_AccessIssue&&(identical(other.issue, issue) || other.issue == issue)&&(identical(other.unavailableReason, unavailableReason) || other.unavailableReason == unavailableReason));
}


@override
int get hashCode => Object.hash(runtimeType,issue,unavailableReason);

@override
String toString() {
  return 'RemoteSubmitErrorView.accessIssue(issue: $issue, unavailableReason: $unavailableReason)';
}


}

/// @nodoc
abstract mixin class $RemoteSubmitErrorView_AccessIssueCopyWith<$Res> implements $RemoteSubmitErrorViewCopyWith<$Res> {
  factory $RemoteSubmitErrorView_AccessIssueCopyWith(RemoteSubmitErrorView_AccessIssue value, $Res Function(RemoteSubmitErrorView_AccessIssue) _then) = _$RemoteSubmitErrorView_AccessIssueCopyWithImpl;
@useResult
$Res call({
 AccessIssue issue, UnavailableReasonView? unavailableReason
});




}
/// @nodoc
class _$RemoteSubmitErrorView_AccessIssueCopyWithImpl<$Res>
    implements $RemoteSubmitErrorView_AccessIssueCopyWith<$Res> {
  _$RemoteSubmitErrorView_AccessIssueCopyWithImpl(this._self, this._then);

  final RemoteSubmitErrorView_AccessIssue _self;
  final $Res Function(RemoteSubmitErrorView_AccessIssue) _then;

/// Create a copy of RemoteSubmitErrorView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? issue = null,Object? unavailableReason = freezed,}) {
  return _then(RemoteSubmitErrorView_AccessIssue(
issue: null == issue ? _self.issue : issue // ignore: cast_nullable_to_non_nullable
as AccessIssue,unavailableReason: freezed == unavailableReason ? _self.unavailableReason : unavailableReason // ignore: cast_nullable_to_non_nullable
as UnavailableReasonView?,
  ));
}


}

/// @nodoc


class RemoteSubmitErrorView_DropboxDisabled extends RemoteSubmitErrorView {
  const RemoteSubmitErrorView_DropboxDisabled(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitErrorView_DropboxDisabled);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitErrorView.dropboxDisabled()';
}


}




/// @nodoc
mixin _$RemoteSubmitKindView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitKindView()';
}


}

/// @nodoc
class $RemoteSubmitKindViewCopyWith<$Res>  {
$RemoteSubmitKindViewCopyWith(RemoteSubmitKindView _, $Res Function(RemoteSubmitKindView) __);
}


/// Adds pattern-matching-related methods to [RemoteSubmitKindView].
extension RemoteSubmitKindViewPatterns on RemoteSubmitKindView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( RemoteSubmitKindView_AddWebDav value)?  addWebDav,TResult Function( RemoteSubmitKindView_ReauthorizeWebDav value)?  reauthorizeWebDav,TResult Function( RemoteSubmitKindView_ConnectDropbox value)?  connectDropbox,TResult Function( RemoteSubmitKindView_ReauthorizeDropbox value)?  reauthorizeDropbox,TResult Function( RemoteSubmitKindView_BrowseFolder value)?  browseFolder,TResult Function( RemoteSubmitKindView_OpenVault value)?  openVault,TResult Function( RemoteSubmitKindView_RecoverAccess value)?  recoverAccess,required TResult orElse(),}){
final _that = this;
switch (_that) {
case RemoteSubmitKindView_AddWebDav() when addWebDav != null:
return addWebDav(_that);case RemoteSubmitKindView_ReauthorizeWebDav() when reauthorizeWebDav != null:
return reauthorizeWebDav(_that);case RemoteSubmitKindView_ConnectDropbox() when connectDropbox != null:
return connectDropbox(_that);case RemoteSubmitKindView_ReauthorizeDropbox() when reauthorizeDropbox != null:
return reauthorizeDropbox(_that);case RemoteSubmitKindView_BrowseFolder() when browseFolder != null:
return browseFolder(_that);case RemoteSubmitKindView_OpenVault() when openVault != null:
return openVault(_that);case RemoteSubmitKindView_RecoverAccess() when recoverAccess != null:
return recoverAccess(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( RemoteSubmitKindView_AddWebDav value)  addWebDav,required TResult Function( RemoteSubmitKindView_ReauthorizeWebDav value)  reauthorizeWebDav,required TResult Function( RemoteSubmitKindView_ConnectDropbox value)  connectDropbox,required TResult Function( RemoteSubmitKindView_ReauthorizeDropbox value)  reauthorizeDropbox,required TResult Function( RemoteSubmitKindView_BrowseFolder value)  browseFolder,required TResult Function( RemoteSubmitKindView_OpenVault value)  openVault,required TResult Function( RemoteSubmitKindView_RecoverAccess value)  recoverAccess,}){
final _that = this;
switch (_that) {
case RemoteSubmitKindView_AddWebDav():
return addWebDav(_that);case RemoteSubmitKindView_ReauthorizeWebDav():
return reauthorizeWebDav(_that);case RemoteSubmitKindView_ConnectDropbox():
return connectDropbox(_that);case RemoteSubmitKindView_ReauthorizeDropbox():
return reauthorizeDropbox(_that);case RemoteSubmitKindView_BrowseFolder():
return browseFolder(_that);case RemoteSubmitKindView_OpenVault():
return openVault(_that);case RemoteSubmitKindView_RecoverAccess():
return recoverAccess(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( RemoteSubmitKindView_AddWebDav value)?  addWebDav,TResult? Function( RemoteSubmitKindView_ReauthorizeWebDav value)?  reauthorizeWebDav,TResult? Function( RemoteSubmitKindView_ConnectDropbox value)?  connectDropbox,TResult? Function( RemoteSubmitKindView_ReauthorizeDropbox value)?  reauthorizeDropbox,TResult? Function( RemoteSubmitKindView_BrowseFolder value)?  browseFolder,TResult? Function( RemoteSubmitKindView_OpenVault value)?  openVault,TResult? Function( RemoteSubmitKindView_RecoverAccess value)?  recoverAccess,}){
final _that = this;
switch (_that) {
case RemoteSubmitKindView_AddWebDav() when addWebDav != null:
return addWebDav(_that);case RemoteSubmitKindView_ReauthorizeWebDav() when reauthorizeWebDav != null:
return reauthorizeWebDav(_that);case RemoteSubmitKindView_ConnectDropbox() when connectDropbox != null:
return connectDropbox(_that);case RemoteSubmitKindView_ReauthorizeDropbox() when reauthorizeDropbox != null:
return reauthorizeDropbox(_that);case RemoteSubmitKindView_BrowseFolder() when browseFolder != null:
return browseFolder(_that);case RemoteSubmitKindView_OpenVault() when openVault != null:
return openVault(_that);case RemoteSubmitKindView_RecoverAccess() when recoverAccess != null:
return recoverAccess(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  addWebDav,TResult Function( String connectionId,  bool fromBrowser,  String browseFolder,  bool modalReauthorize)?  reauthorizeWebDav,TResult Function()?  connectDropbox,TResult Function( String connectionId,  bool fromBrowser,  String browseFolder)?  reauthorizeDropbox,TResult Function( String connectionId,  String folderPath)?  browseFolder,TResult Function()?  openVault,TResult Function( AccessIntentKind action)?  recoverAccess,required TResult orElse(),}) {final _that = this;
switch (_that) {
case RemoteSubmitKindView_AddWebDav() when addWebDav != null:
return addWebDav();case RemoteSubmitKindView_ReauthorizeWebDav() when reauthorizeWebDav != null:
return reauthorizeWebDav(_that.connectionId,_that.fromBrowser,_that.browseFolder,_that.modalReauthorize);case RemoteSubmitKindView_ConnectDropbox() when connectDropbox != null:
return connectDropbox();case RemoteSubmitKindView_ReauthorizeDropbox() when reauthorizeDropbox != null:
return reauthorizeDropbox(_that.connectionId,_that.fromBrowser,_that.browseFolder);case RemoteSubmitKindView_BrowseFolder() when browseFolder != null:
return browseFolder(_that.connectionId,_that.folderPath);case RemoteSubmitKindView_OpenVault() when openVault != null:
return openVault();case RemoteSubmitKindView_RecoverAccess() when recoverAccess != null:
return recoverAccess(_that.action);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  addWebDav,required TResult Function( String connectionId,  bool fromBrowser,  String browseFolder,  bool modalReauthorize)  reauthorizeWebDav,required TResult Function()  connectDropbox,required TResult Function( String connectionId,  bool fromBrowser,  String browseFolder)  reauthorizeDropbox,required TResult Function( String connectionId,  String folderPath)  browseFolder,required TResult Function()  openVault,required TResult Function( AccessIntentKind action)  recoverAccess,}) {final _that = this;
switch (_that) {
case RemoteSubmitKindView_AddWebDav():
return addWebDav();case RemoteSubmitKindView_ReauthorizeWebDav():
return reauthorizeWebDav(_that.connectionId,_that.fromBrowser,_that.browseFolder,_that.modalReauthorize);case RemoteSubmitKindView_ConnectDropbox():
return connectDropbox();case RemoteSubmitKindView_ReauthorizeDropbox():
return reauthorizeDropbox(_that.connectionId,_that.fromBrowser,_that.browseFolder);case RemoteSubmitKindView_BrowseFolder():
return browseFolder(_that.connectionId,_that.folderPath);case RemoteSubmitKindView_OpenVault():
return openVault();case RemoteSubmitKindView_RecoverAccess():
return recoverAccess(_that.action);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  addWebDav,TResult? Function( String connectionId,  bool fromBrowser,  String browseFolder,  bool modalReauthorize)?  reauthorizeWebDav,TResult? Function()?  connectDropbox,TResult? Function( String connectionId,  bool fromBrowser,  String browseFolder)?  reauthorizeDropbox,TResult? Function( String connectionId,  String folderPath)?  browseFolder,TResult? Function()?  openVault,TResult? Function( AccessIntentKind action)?  recoverAccess,}) {final _that = this;
switch (_that) {
case RemoteSubmitKindView_AddWebDav() when addWebDav != null:
return addWebDav();case RemoteSubmitKindView_ReauthorizeWebDav() when reauthorizeWebDav != null:
return reauthorizeWebDav(_that.connectionId,_that.fromBrowser,_that.browseFolder,_that.modalReauthorize);case RemoteSubmitKindView_ConnectDropbox() when connectDropbox != null:
return connectDropbox();case RemoteSubmitKindView_ReauthorizeDropbox() when reauthorizeDropbox != null:
return reauthorizeDropbox(_that.connectionId,_that.fromBrowser,_that.browseFolder);case RemoteSubmitKindView_BrowseFolder() when browseFolder != null:
return browseFolder(_that.connectionId,_that.folderPath);case RemoteSubmitKindView_OpenVault() when openVault != null:
return openVault();case RemoteSubmitKindView_RecoverAccess() when recoverAccess != null:
return recoverAccess(_that.action);case _:
  return null;

}
}

}

/// @nodoc


class RemoteSubmitKindView_AddWebDav extends RemoteSubmitKindView {
  const RemoteSubmitKindView_AddWebDav(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView_AddWebDav);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitKindView.addWebDav()';
}


}




/// @nodoc


class RemoteSubmitKindView_ReauthorizeWebDav extends RemoteSubmitKindView {
  const RemoteSubmitKindView_ReauthorizeWebDav({required this.connectionId, required this.fromBrowser, required this.browseFolder, required this.modalReauthorize}): super._();
  

 final  String connectionId;
 final  bool fromBrowser;
 final  String browseFolder;
 final  bool modalReauthorize;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RemoteSubmitKindView_ReauthorizeWebDavCopyWith<RemoteSubmitKindView_ReauthorizeWebDav> get copyWith => _$RemoteSubmitKindView_ReauthorizeWebDavCopyWithImpl<RemoteSubmitKindView_ReauthorizeWebDav>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView_ReauthorizeWebDav&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId)&&(identical(other.fromBrowser, fromBrowser) || other.fromBrowser == fromBrowser)&&(identical(other.browseFolder, browseFolder) || other.browseFolder == browseFolder)&&(identical(other.modalReauthorize, modalReauthorize) || other.modalReauthorize == modalReauthorize));
}


@override
int get hashCode => Object.hash(runtimeType,connectionId,fromBrowser,browseFolder,modalReauthorize);

@override
String toString() {
  return 'RemoteSubmitKindView.reauthorizeWebDav(connectionId: $connectionId, fromBrowser: $fromBrowser, browseFolder: $browseFolder, modalReauthorize: $modalReauthorize)';
}


}

/// @nodoc
abstract mixin class $RemoteSubmitKindView_ReauthorizeWebDavCopyWith<$Res> implements $RemoteSubmitKindViewCopyWith<$Res> {
  factory $RemoteSubmitKindView_ReauthorizeWebDavCopyWith(RemoteSubmitKindView_ReauthorizeWebDav value, $Res Function(RemoteSubmitKindView_ReauthorizeWebDav) _then) = _$RemoteSubmitKindView_ReauthorizeWebDavCopyWithImpl;
@useResult
$Res call({
 String connectionId, bool fromBrowser, String browseFolder, bool modalReauthorize
});




}
/// @nodoc
class _$RemoteSubmitKindView_ReauthorizeWebDavCopyWithImpl<$Res>
    implements $RemoteSubmitKindView_ReauthorizeWebDavCopyWith<$Res> {
  _$RemoteSubmitKindView_ReauthorizeWebDavCopyWithImpl(this._self, this._then);

  final RemoteSubmitKindView_ReauthorizeWebDav _self;
  final $Res Function(RemoteSubmitKindView_ReauthorizeWebDav) _then;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? connectionId = null,Object? fromBrowser = null,Object? browseFolder = null,Object? modalReauthorize = null,}) {
  return _then(RemoteSubmitKindView_ReauthorizeWebDav(
connectionId: null == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String,fromBrowser: null == fromBrowser ? _self.fromBrowser : fromBrowser // ignore: cast_nullable_to_non_nullable
as bool,browseFolder: null == browseFolder ? _self.browseFolder : browseFolder // ignore: cast_nullable_to_non_nullable
as String,modalReauthorize: null == modalReauthorize ? _self.modalReauthorize : modalReauthorize // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class RemoteSubmitKindView_ConnectDropbox extends RemoteSubmitKindView {
  const RemoteSubmitKindView_ConnectDropbox(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView_ConnectDropbox);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitKindView.connectDropbox()';
}


}




/// @nodoc


class RemoteSubmitKindView_ReauthorizeDropbox extends RemoteSubmitKindView {
  const RemoteSubmitKindView_ReauthorizeDropbox({required this.connectionId, required this.fromBrowser, required this.browseFolder}): super._();
  

 final  String connectionId;
 final  bool fromBrowser;
 final  String browseFolder;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RemoteSubmitKindView_ReauthorizeDropboxCopyWith<RemoteSubmitKindView_ReauthorizeDropbox> get copyWith => _$RemoteSubmitKindView_ReauthorizeDropboxCopyWithImpl<RemoteSubmitKindView_ReauthorizeDropbox>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView_ReauthorizeDropbox&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId)&&(identical(other.fromBrowser, fromBrowser) || other.fromBrowser == fromBrowser)&&(identical(other.browseFolder, browseFolder) || other.browseFolder == browseFolder));
}


@override
int get hashCode => Object.hash(runtimeType,connectionId,fromBrowser,browseFolder);

@override
String toString() {
  return 'RemoteSubmitKindView.reauthorizeDropbox(connectionId: $connectionId, fromBrowser: $fromBrowser, browseFolder: $browseFolder)';
}


}

/// @nodoc
abstract mixin class $RemoteSubmitKindView_ReauthorizeDropboxCopyWith<$Res> implements $RemoteSubmitKindViewCopyWith<$Res> {
  factory $RemoteSubmitKindView_ReauthorizeDropboxCopyWith(RemoteSubmitKindView_ReauthorizeDropbox value, $Res Function(RemoteSubmitKindView_ReauthorizeDropbox) _then) = _$RemoteSubmitKindView_ReauthorizeDropboxCopyWithImpl;
@useResult
$Res call({
 String connectionId, bool fromBrowser, String browseFolder
});




}
/// @nodoc
class _$RemoteSubmitKindView_ReauthorizeDropboxCopyWithImpl<$Res>
    implements $RemoteSubmitKindView_ReauthorizeDropboxCopyWith<$Res> {
  _$RemoteSubmitKindView_ReauthorizeDropboxCopyWithImpl(this._self, this._then);

  final RemoteSubmitKindView_ReauthorizeDropbox _self;
  final $Res Function(RemoteSubmitKindView_ReauthorizeDropbox) _then;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? connectionId = null,Object? fromBrowser = null,Object? browseFolder = null,}) {
  return _then(RemoteSubmitKindView_ReauthorizeDropbox(
connectionId: null == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String,fromBrowser: null == fromBrowser ? _self.fromBrowser : fromBrowser // ignore: cast_nullable_to_non_nullable
as bool,browseFolder: null == browseFolder ? _self.browseFolder : browseFolder // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class RemoteSubmitKindView_BrowseFolder extends RemoteSubmitKindView {
  const RemoteSubmitKindView_BrowseFolder({required this.connectionId, required this.folderPath}): super._();
  

 final  String connectionId;
 final  String folderPath;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RemoteSubmitKindView_BrowseFolderCopyWith<RemoteSubmitKindView_BrowseFolder> get copyWith => _$RemoteSubmitKindView_BrowseFolderCopyWithImpl<RemoteSubmitKindView_BrowseFolder>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView_BrowseFolder&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId)&&(identical(other.folderPath, folderPath) || other.folderPath == folderPath));
}


@override
int get hashCode => Object.hash(runtimeType,connectionId,folderPath);

@override
String toString() {
  return 'RemoteSubmitKindView.browseFolder(connectionId: $connectionId, folderPath: $folderPath)';
}


}

/// @nodoc
abstract mixin class $RemoteSubmitKindView_BrowseFolderCopyWith<$Res> implements $RemoteSubmitKindViewCopyWith<$Res> {
  factory $RemoteSubmitKindView_BrowseFolderCopyWith(RemoteSubmitKindView_BrowseFolder value, $Res Function(RemoteSubmitKindView_BrowseFolder) _then) = _$RemoteSubmitKindView_BrowseFolderCopyWithImpl;
@useResult
$Res call({
 String connectionId, String folderPath
});




}
/// @nodoc
class _$RemoteSubmitKindView_BrowseFolderCopyWithImpl<$Res>
    implements $RemoteSubmitKindView_BrowseFolderCopyWith<$Res> {
  _$RemoteSubmitKindView_BrowseFolderCopyWithImpl(this._self, this._then);

  final RemoteSubmitKindView_BrowseFolder _self;
  final $Res Function(RemoteSubmitKindView_BrowseFolder) _then;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? connectionId = null,Object? folderPath = null,}) {
  return _then(RemoteSubmitKindView_BrowseFolder(
connectionId: null == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String,folderPath: null == folderPath ? _self.folderPath : folderPath // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class RemoteSubmitKindView_OpenVault extends RemoteSubmitKindView {
  const RemoteSubmitKindView_OpenVault(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView_OpenVault);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitKindView.openVault()';
}


}




/// @nodoc


class RemoteSubmitKindView_RecoverAccess extends RemoteSubmitKindView {
  const RemoteSubmitKindView_RecoverAccess({required this.action}): super._();
  

 final  AccessIntentKind action;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RemoteSubmitKindView_RecoverAccessCopyWith<RemoteSubmitKindView_RecoverAccess> get copyWith => _$RemoteSubmitKindView_RecoverAccessCopyWithImpl<RemoteSubmitKindView_RecoverAccess>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitKindView_RecoverAccess&&(identical(other.action, action) || other.action == action));
}


@override
int get hashCode => Object.hash(runtimeType,action);

@override
String toString() {
  return 'RemoteSubmitKindView.recoverAccess(action: $action)';
}


}

/// @nodoc
abstract mixin class $RemoteSubmitKindView_RecoverAccessCopyWith<$Res> implements $RemoteSubmitKindViewCopyWith<$Res> {
  factory $RemoteSubmitKindView_RecoverAccessCopyWith(RemoteSubmitKindView_RecoverAccess value, $Res Function(RemoteSubmitKindView_RecoverAccess) _then) = _$RemoteSubmitKindView_RecoverAccessCopyWithImpl;
@useResult
$Res call({
 AccessIntentKind action
});




}
/// @nodoc
class _$RemoteSubmitKindView_RecoverAccessCopyWithImpl<$Res>
    implements $RemoteSubmitKindView_RecoverAccessCopyWith<$Res> {
  _$RemoteSubmitKindView_RecoverAccessCopyWithImpl(this._self, this._then);

  final RemoteSubmitKindView_RecoverAccess _self;
  final $Res Function(RemoteSubmitKindView_RecoverAccess) _then;

/// Create a copy of RemoteSubmitKindView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? action = null,}) {
  return _then(RemoteSubmitKindView_RecoverAccess(
action: null == action ? _self.action : action // ignore: cast_nullable_to_non_nullable
as AccessIntentKind,
  ));
}


}

/// @nodoc
mixin _$RemoteSubmitNavigationView {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitNavigationView);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitNavigationView()';
}


}

/// @nodoc
class $RemoteSubmitNavigationViewCopyWith<$Res>  {
$RemoteSubmitNavigationViewCopyWith(RemoteSubmitNavigationView _, $Res Function(RemoteSubmitNavigationView) __);
}


/// Adds pattern-matching-related methods to [RemoteSubmitNavigationView].
extension RemoteSubmitNavigationViewPatterns on RemoteSubmitNavigationView {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( RemoteSubmitNavigationView_Unchanged value)?  unchanged,TResult Function( RemoteSubmitNavigationView_Connections value)?  connections,TResult Function( RemoteSubmitNavigationView_Browser value)?  browser,TResult Function( RemoteSubmitNavigationView_Close value)?  close,required TResult orElse(),}){
final _that = this;
switch (_that) {
case RemoteSubmitNavigationView_Unchanged() when unchanged != null:
return unchanged(_that);case RemoteSubmitNavigationView_Connections() when connections != null:
return connections(_that);case RemoteSubmitNavigationView_Browser() when browser != null:
return browser(_that);case RemoteSubmitNavigationView_Close() when close != null:
return close(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( RemoteSubmitNavigationView_Unchanged value)  unchanged,required TResult Function( RemoteSubmitNavigationView_Connections value)  connections,required TResult Function( RemoteSubmitNavigationView_Browser value)  browser,required TResult Function( RemoteSubmitNavigationView_Close value)  close,}){
final _that = this;
switch (_that) {
case RemoteSubmitNavigationView_Unchanged():
return unchanged(_that);case RemoteSubmitNavigationView_Connections():
return connections(_that);case RemoteSubmitNavigationView_Browser():
return browser(_that);case RemoteSubmitNavigationView_Close():
return close(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( RemoteSubmitNavigationView_Unchanged value)?  unchanged,TResult? Function( RemoteSubmitNavigationView_Connections value)?  connections,TResult? Function( RemoteSubmitNavigationView_Browser value)?  browser,TResult? Function( RemoteSubmitNavigationView_Close value)?  close,}){
final _that = this;
switch (_that) {
case RemoteSubmitNavigationView_Unchanged() when unchanged != null:
return unchanged(_that);case RemoteSubmitNavigationView_Connections() when connections != null:
return connections(_that);case RemoteSubmitNavigationView_Browser() when browser != null:
return browser(_that);case RemoteSubmitNavigationView_Close() when close != null:
return close(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  unchanged,TResult Function()?  connections,TResult Function( String connectionId,  String browseFolder)?  browser,TResult Function()?  close,required TResult orElse(),}) {final _that = this;
switch (_that) {
case RemoteSubmitNavigationView_Unchanged() when unchanged != null:
return unchanged();case RemoteSubmitNavigationView_Connections() when connections != null:
return connections();case RemoteSubmitNavigationView_Browser() when browser != null:
return browser(_that.connectionId,_that.browseFolder);case RemoteSubmitNavigationView_Close() when close != null:
return close();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  unchanged,required TResult Function()  connections,required TResult Function( String connectionId,  String browseFolder)  browser,required TResult Function()  close,}) {final _that = this;
switch (_that) {
case RemoteSubmitNavigationView_Unchanged():
return unchanged();case RemoteSubmitNavigationView_Connections():
return connections();case RemoteSubmitNavigationView_Browser():
return browser(_that.connectionId,_that.browseFolder);case RemoteSubmitNavigationView_Close():
return close();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  unchanged,TResult? Function()?  connections,TResult? Function( String connectionId,  String browseFolder)?  browser,TResult? Function()?  close,}) {final _that = this;
switch (_that) {
case RemoteSubmitNavigationView_Unchanged() when unchanged != null:
return unchanged();case RemoteSubmitNavigationView_Connections() when connections != null:
return connections();case RemoteSubmitNavigationView_Browser() when browser != null:
return browser(_that.connectionId,_that.browseFolder);case RemoteSubmitNavigationView_Close() when close != null:
return close();case _:
  return null;

}
}

}

/// @nodoc


class RemoteSubmitNavigationView_Unchanged extends RemoteSubmitNavigationView {
  const RemoteSubmitNavigationView_Unchanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitNavigationView_Unchanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitNavigationView.unchanged()';
}


}




/// @nodoc


class RemoteSubmitNavigationView_Connections extends RemoteSubmitNavigationView {
  const RemoteSubmitNavigationView_Connections(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitNavigationView_Connections);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitNavigationView.connections()';
}


}




/// @nodoc


class RemoteSubmitNavigationView_Browser extends RemoteSubmitNavigationView {
  const RemoteSubmitNavigationView_Browser({required this.connectionId, required this.browseFolder}): super._();
  

 final  String connectionId;
 final  String browseFolder;

/// Create a copy of RemoteSubmitNavigationView
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RemoteSubmitNavigationView_BrowserCopyWith<RemoteSubmitNavigationView_Browser> get copyWith => _$RemoteSubmitNavigationView_BrowserCopyWithImpl<RemoteSubmitNavigationView_Browser>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitNavigationView_Browser&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId)&&(identical(other.browseFolder, browseFolder) || other.browseFolder == browseFolder));
}


@override
int get hashCode => Object.hash(runtimeType,connectionId,browseFolder);

@override
String toString() {
  return 'RemoteSubmitNavigationView.browser(connectionId: $connectionId, browseFolder: $browseFolder)';
}


}

/// @nodoc
abstract mixin class $RemoteSubmitNavigationView_BrowserCopyWith<$Res> implements $RemoteSubmitNavigationViewCopyWith<$Res> {
  factory $RemoteSubmitNavigationView_BrowserCopyWith(RemoteSubmitNavigationView_Browser value, $Res Function(RemoteSubmitNavigationView_Browser) _then) = _$RemoteSubmitNavigationView_BrowserCopyWithImpl;
@useResult
$Res call({
 String connectionId, String browseFolder
});




}
/// @nodoc
class _$RemoteSubmitNavigationView_BrowserCopyWithImpl<$Res>
    implements $RemoteSubmitNavigationView_BrowserCopyWith<$Res> {
  _$RemoteSubmitNavigationView_BrowserCopyWithImpl(this._self, this._then);

  final RemoteSubmitNavigationView_Browser _self;
  final $Res Function(RemoteSubmitNavigationView_Browser) _then;

/// Create a copy of RemoteSubmitNavigationView
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? connectionId = null,Object? browseFolder = null,}) {
  return _then(RemoteSubmitNavigationView_Browser(
connectionId: null == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String,browseFolder: null == browseFolder ? _self.browseFolder : browseFolder // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class RemoteSubmitNavigationView_Close extends RemoteSubmitNavigationView {
  const RemoteSubmitNavigationView_Close(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RemoteSubmitNavigationView_Close);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'RemoteSubmitNavigationView.close()';
}


}




// dart format on
