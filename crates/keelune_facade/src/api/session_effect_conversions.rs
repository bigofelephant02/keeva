use super::{
    menu::{MenuItemActionView, StatusTitleKindView},
    session_views::{EffectView, StatusItemActionView, StatusItemView},
};
use keelune_core::Effect;

impl From<Effect> for EffectView {
    fn from(value: Effect) -> Self {
        match value {
            Effect::PickOpenFile { .. }
            | Effect::PickSaveFile { .. }
            | Effect::CreateReference { .. }
            | Effect::ReleaseReference { .. }
            | Effect::DiscardHandle { .. }
            | Effect::ReadFile { .. }
            | Effect::AtomicReplace { .. }
            | Effect::WriteNewFile { .. }
            | Effect::DiscardSaveGrant { .. } => file_effect(value),
            Effect::LocalIpcListen { .. }
            | Effect::LocalIpcStop { .. }
            | Effect::LocalIpcSend { .. }
            | Effect::LocalIpcClose { .. } => ipc_effect(value),
            Effect::KeychainPut { .. }
            | Effect::KeychainGet { .. }
            | Effect::KeychainDelete { .. }
            | Effect::KeychainList { .. }
            | Effect::BiometricCapability { .. }
            | Effect::ClipboardWrite { .. }
            | Effect::ClipboardClearIfToken { .. } => security_effect(value),
            Effect::ClipboardReadImage { .. }
            | Effect::CaptureScreenImage { .. }
            | Effect::PickPhotoImage { .. }
            | Effect::CaptureCameraImage { .. } => media_effect(value),
            Effect::OpenUrl { .. }
            | Effect::OpenWebAuth { .. }
            | Effect::RevealInFileManager { .. }
            | Effect::SetStatusItem { .. }
            | Effect::ActivateWindow
            | Effect::HideWindow
            | Effect::RequestApplicationTermination
            | Effect::WakeAt { .. } => ui_effect(value),
        }
    }
}

fn file_effect(value: Effect) -> EffectView {
    match value {
        Effect::PickOpenFile { token, extensions } => {
            EffectView::PickOpenFile { token, extensions }
        }
        Effect::PickSaveFile {
            token,
            suggested_name,
            extensions,
        } => EffectView::PickSaveFile {
            token,
            suggested_name,
            extensions,
        },
        Effect::CreateReference { token, handle } => EffectView::CreateReference { token, handle },
        Effect::ReleaseReference { reference } => EffectView::ReleaseReference { reference },
        Effect::DiscardHandle { handle } => EffectView::DiscardHandle { handle },
        Effect::ReadFile {
            token,
            reference,
            max_bytes,
        } => EffectView::ReadFile {
            token,
            reference,
            max_bytes,
        },
        Effect::AtomicReplace {
            token,
            reference,
            mut bytes,
        } => EffectView::AtomicReplace {
            token,
            reference,
            bytes: std::mem::take(&mut *bytes),
        },
        Effect::WriteNewFile {
            token,
            grant,
            mut bytes,
        } => EffectView::WriteNewFile {
            token,
            grant,
            bytes: std::mem::take(&mut *bytes),
        },
        Effect::DiscardSaveGrant { grant } => EffectView::DiscardSaveGrant { grant },
        _ => unreachable!("non-file effect routed to file_effect"),
    }
}

fn ipc_effect(value: Effect) -> EffectView {
    match value {
        Effect::LocalIpcListen { token, endpoint } => {
            EffectView::LocalIpcListen { token, endpoint }
        }
        Effect::LocalIpcStop { token, endpoint } => EffectView::LocalIpcStop { token, endpoint },
        Effect::LocalIpcSend {
            token,
            connection_id,
            mut bytes,
        } => EffectView::LocalIpcSend {
            token,
            connection_id,
            bytes: std::mem::take(&mut *bytes),
        },
        Effect::LocalIpcClose {
            token,
            connection_id,
        } => EffectView::LocalIpcClose {
            token,
            connection_id,
        },
        _ => unreachable!("non-ipc effect routed to ipc_effect"),
    }
}

fn security_effect(value: Effect) -> EffectView {
    match value {
        Effect::KeychainPut {
            token,
            account,
            policy,
            mut bytes,
        } => EffectView::KeychainPut {
            token,
            account,
            policy: policy.as_str().to_owned(),
            bytes: std::mem::take(&mut *bytes),
        },
        Effect::KeychainGet {
            token,
            account,
            interactive,
        } => EffectView::KeychainGet {
            token,
            account,
            interactive,
        },
        Effect::KeychainDelete { token, account } => EffectView::KeychainDelete { token, account },
        Effect::KeychainList { token } => EffectView::KeychainList { token },
        Effect::BiometricCapability { token } => EffectView::BiometricCapability { token },
        Effect::ClipboardWrite {
            token,
            text,
            concealed,
        } => EffectView::ClipboardWrite {
            token,
            text: text.to_string(),
            concealed,
        },
        Effect::ClipboardClearIfToken {
            token,
            clipboard_token,
        } => EffectView::ClipboardClearIfToken {
            token,
            clipboard_token,
        },
        _ => unreachable!("non-security effect routed to security_effect"),
    }
}

fn media_effect(value: Effect) -> EffectView {
    match value {
        Effect::ClipboardReadImage {
            token,
            max_edge_px,
            max_bytes,
        } => EffectView::ClipboardReadImage {
            token,
            max_edge_px,
            max_bytes,
        },
        Effect::CaptureScreenImage {
            token,
            display_id,
            exclude_self,
            max_edge_px,
            max_bytes,
        } => EffectView::CaptureScreenImage {
            token,
            display_id,
            exclude_self,
            max_edge_px,
            max_bytes,
        },
        Effect::PickPhotoImage {
            token,
            max_edge_px,
            max_bytes,
        } => EffectView::PickPhotoImage {
            token,
            max_edge_px,
            max_bytes,
        },
        Effect::CaptureCameraImage {
            token,
            max_edge_px,
            max_bytes,
        } => EffectView::CaptureCameraImage {
            token,
            max_edge_px,
            max_bytes,
        },
        _ => unreachable!("non-media effect routed to media_effect"),
    }
}

fn ui_effect(value: Effect) -> EffectView {
    match value {
        Effect::OpenUrl { token, url } => EffectView::OpenUrl { token, url },
        Effect::OpenWebAuth {
            token,
            auth_url,
            callback_scheme,
        } => EffectView::OpenWebAuth {
            token,
            auth_url: auth_url.to_string(),
            callback_scheme,
        },
        Effect::RevealInFileManager { reference } => EffectView::RevealInFileManager { reference },
        Effect::SetStatusItem { item } => EffectView::SetStatusItem {
            item: item.map(|item| {
                let (title_kind, vault_name) = StatusTitleKindView::parse_header(&item.header);
                StatusItemView {
                    header: item.header,
                    primary_reference: item.primary_reference,
                    title_kind,
                    vault_name,
                    actions: item
                        .actions
                        .into_iter()
                        .map(|action| StatusItemActionView {
                            action: MenuItemActionView::from_core_id(&action.id),
                            id: action.id,
                            title: action.title,
                            enabled: action.enabled,
                            reference: action.reference,
                            separator_before: action.separator_before,
                        })
                        .collect(),
                }
            }),
        },
        Effect::ActivateWindow => EffectView::ActivateWindow,
        Effect::HideWindow => EffectView::HideWindow,
        Effect::RequestApplicationTermination => EffectView::RequestApplicationTermination,
        Effect::WakeAt { at_ms } => EffectView::WakeAt { at_ms },
        _ => unreachable!("non-ui effect routed to ui_effect"),
    }
}
