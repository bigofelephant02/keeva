use crate::api::{
    BridgeAttachmentRetirementScope, BridgeReadError, BridgeVaultMetadataMutation,
    BridgeVaultSettings, BridgeVaultSettingsInput, BridgeVaultSettingsLimit,
    BridgeVaultSettingsLimitMode as Mode, BridgeVaultSettingsSizeUnit as Unit,
    query_vault_settings,
};

pub(crate) enum Plan {
    Invalid,
    Unchanged,
    Ready(BridgeVaultMetadataMutation),
}

fn limit(input: &BridgeVaultSettingsLimit, current: Option<i64>, unit: i64) -> Option<Option<i64>> {
    match input.mode {
        Mode::Keep => Some(current),
        Mode::Unlimited => Some(Some(-1)),
        Mode::Limited => {
            let text = input.text.trim();
            let unsigned = text.strip_prefix(['+', '-']).unwrap_or(text);
            let value = if let Some(hex) = unsigned
                .strip_prefix("0x")
                .or_else(|| unsigned.strip_prefix("0X"))
            {
                if hex.starts_with(['+', '-']) {
                    return None;
                }
                let value = i64::from_str_radix(hex, 16).ok()?;
                if text.starts_with('-') { -value } else { value }
            } else {
                text.parse::<i64>().ok()?
            };
            (value >= 0).then_some(())?;
            let value = value.checked_mul(unit)?;
            vault_domain::input_policy::validate_history_limit(value).ok()?;
            Some(Some(value))
        }
    }
}

fn compare(current: BridgeVaultSettings, input: &BridgeVaultSettingsInput) -> Plan {
    let size_unit = match input.size_unit {
        Unit::Bytes => 1,
        Unit::Kibibytes => 1024,
        Unit::Mebibytes => 1024 * 1024,
    };
    let Some(items) = limit(&input.history_items, current.history_max_items, 1) else {
        return Plan::Invalid;
    };
    let Some(size) = limit(&input.history_size, current.history_max_size, size_unit) else {
        return Plan::Invalid;
    };
    let name_changed = input.name != current.name.as_deref().unwrap_or_default();
    if name_changed && !crate::interaction_policy::valid_vault_name(&input.name) {
        return Plan::Invalid;
    }
    let history_max_items = items.filter(|value| Some(*value) != current.history_max_items);
    let history_max_size = size.filter(|value| Some(*value) != current.history_max_size);
    let recycle_bin_enabled = input
        .recycle_bin_enabled
        .filter(|value| Some(*value) != current.recycle_bin_enabled);
    let edit = vault_domain::VaultMetadataEdit {
        name: name_changed.then_some(input.name.as_str()),
        history_max_items,
        history_max_size,
        recycle_bin_enabled,
        confirm_history_pruning: false,
    };
    let history_changed = edit.changes_history_limits();
    if !name_changed && !history_changed && recycle_bin_enabled.is_none() {
        return Plan::Unchanged;
    }
    Plan::Ready(BridgeVaultMetadataMutation {
        name: name_changed.then(|| input.name.clone()),
        history_max_items,
        history_max_size,
        recycle_bin_enabled,
        confirm_history_pruning: history_changed,
    })
}

pub(crate) fn plan(
    scope: BridgeAttachmentRetirementScope,
    revision: u64,
    input: &BridgeVaultSettingsInput,
) -> Result<Plan, BridgeReadError> {
    let state = query_vault_settings(scope.host, scope.session, scope.epoch)?;
    if state.revision != revision {
        return Err(BridgeReadError::Conflict);
    }
    Ok(compare(state, input))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn confirmation_depends_on_the_exact_stored_limit() {
        let settings = || BridgeVaultSettings {
            epoch: 1,
            revision: 1,
            name: None,
            history_max_items: None,
            history_max_size: Some(2048),
            recycle_bin_enabled: None,
            recycle_bin_group: None,
        };
        let mut input = BridgeVaultSettingsInput {
            name: String::new(),
            history_items: BridgeVaultSettingsLimit {
                mode: Mode::Keep,
                text: String::new(),
            },
            history_size: BridgeVaultSettingsLimit {
                mode: Mode::Limited,
                text: "2".into(),
            },
            size_unit: Unit::Kibibytes,
            recycle_bin_enabled: None,
        };
        assert!(matches!(compare(settings(), &input), Plan::Unchanged));

        input.history_size.text = "1".into();
        let Plan::Ready(change) = compare(settings(), &input) else {
            panic!("expected the lower history limit to be submitted");
        };
        assert_eq!(change.history_max_size, Some(1024));
        assert!(change.confirm_history_pruning);

        input.history_size.text = i64::MAX.to_string();
        assert!(matches!(compare(settings(), &input), Plan::Invalid));
    }

    #[test]
    fn planned_history_limit_must_fit_the_metadata_model_after_unit_conversion() {
        let input = |text: String| BridgeVaultSettingsLimit {
            mode: Mode::Limited,
            text,
        };
        let maximum = isize::MAX as i64;
        assert_eq!(
            limit(&input(maximum.to_string()), None, 1),
            Some(Some(maximum))
        );
        assert_eq!(
            limit(&input((maximum / 1024 + 1).to_string()), None, 1024),
            None
        );
    }
}
